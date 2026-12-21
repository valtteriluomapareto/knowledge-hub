import Foundation
@testable import KnowledgeHubCore
import Testing
@testable import KnowledgeHub

@MainActor
struct CaptureEditorTests {
  let repo = Repository(id: 1, fullName: "alex/fieldnotes", branch: "main")

  @Test func settingsChangeKeepsOriginalAttemptAndNewCaptureResetsSource() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let source = try #require(URL(string: "https://example.org/bike"))
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let service = InboxService(
      keychain: store,
      client: GitHubClient { _ in
        throw URLError(.notConnectedToInternet)
      }, queue: CaptureQueue(directory: folder))
    let editor = CaptureEditor(
      draft: Capture(text: source.absoluteString, sourceURL: source), service: service)
    await editor.refresh()
    #expect(!editor.edited)
    editor.draft.comment = "Added"
    #expect(editor.edited)
    editor.draft.text = "Edited body"
    editor.draft.comment = "For later"
    await editor.save()
    let original = try #require(editor.session.note)
    #expect(String(decoding: original.bytes, as: UTF8.self).contains(source.absoluteString))
    #expect(editor.session.state == .finished(.queued))
    let other = Repository(id: 2, fullName: "alex/books", branch: "other")
    try await store.store(GitHubAccount(repository: other, token: "fixture"))
    await editor.refresh()
    #expect(editor.repository == other)
    #expect(editor.destination == repo)
    #expect(editor.draft.markdown == "Edited body\n\nFor later")
    await editor.session.retry()
    #expect(editor.session.state == .finished(.failed(.destinationChanged)))
    #expect(editor.session.note?.path == original.path)
    editor.startOver()
    #expect(editor.session.state == .ready)
    #expect(editor.destination == other)
    #expect(editor.draft.sourceURL == nil)
    #expect(editor.draft.markdown.isEmpty)
    editor.draft.comment = "Copy only"
    #expect(!editor.canSave)
    #expect(editor.draft.markdown == "Copy only")
    editor.draft.text = "Next note"
    #expect(editor.canSave)
    await editor.save()
    #expect(editor.session.note?.repository == other)
    #expect(editor.session.note?.path != original.path)
    try await service.disconnect()
    await editor.refresh()
    #expect(editor.repository == nil)
  }

  @Test func setupFlowRequiresExplicitConfirmation() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    let client = GitHubClient { request in
      let record =
        #"{"id":1,"full_name":"alex/fieldnotes","private":true,"visibility":"private","default_branch":"main"}"#
      let body = request.url?.path == "/user/repos" ? "[\(record)]" : record
      return .init(status: 200, data: Data(body.utf8))
    }
    let setup = RepositorySetup(
      repository: nil, service: InboxService(keychain: store, client: client))
    setup.token = "fixture"
    await setup.discover()
    #expect(setup.selection == repo)
    #expect(try await store.read() == nil)
    setup.editToken()
    #expect(setup.selection == nil)
    await setup.connect()
    #expect(try await store.read() == nil)
    setup.token = "replacement"
    await setup.discover()
    await setup.connect()
    #expect(setup.repository == repo)
    #expect(setup.token.isEmpty)
    #expect(try await store.read()?.token == "replacement")
    await setup.disconnect()
    #expect(setup.repository == nil)
    #expect(try await store.read() == nil)
  }
}

extension CaptureEditorTests {
  @Test func backDuringRepeatedLookupDoesNotReopenPicker() async throws {
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    let client = GitHubClient { _ in
      signal.yield()
      for await _ in resume { break }
      return .init(status: 200, data: Data("[]".utf8))
    }
    let setup = RepositorySetup(repository: nil, service: InboxService(client: client))
    setup.token = "fixture"
    let task = Task { await setup.discover() }
    for await _ in started { break }
    await setup.discover()
    setup.back()
    release.finish()
    await task.value
    #expect(setup.page == .token)
    #expect(setup.choices == nil)
  }
}

extension CaptureEditorTests {
  @Test func replacementTokenStartsMaskedAfterBack() {
    let setup = RepositorySetup(repository: repo)
    setup.editToken()
    setup.revealed = true
    setup.token = "sample"
    setup.back()
    #expect(!setup.revealed)
    #expect(setup.token.isEmpty)
    setup.editToken()
    #expect(!setup.revealed)
  }
}

extension CaptureEditorTests {
  @Test func unavailableContainerKeepsEditableDraft() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let editor = CaptureEditor(
      draft: Capture(text: "Draft", comment: "Keep"),
      service: InboxService(
        keychain: store,
        client: GitHubClient { _ in
          Issue.record("Storage must succeed before any network request")
          throw CaptureFailure.offline
        }, queue: nil))
    await editor.refresh()
    await editor.save()
    #expect(editor.session.state == .ready)
    #expect(editor.session.lastError == .storage)
    #expect(editor.draft.markdown == "Draft\n\nKeep")
    #expect(editor.canSave)
    try await store.remove()
  }
}
