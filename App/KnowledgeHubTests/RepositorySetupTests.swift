import Foundation
import Testing
@testable import KnowledgeHub
@testable import KnowledgeHubCore

private let repoJSON =
  #"{"id":7,"full_name":"ava/notes","private":true,"visibility":"private","default_branch":"main"}"#
private let original = GitHubAccount(
  repository: Repository(id: 3, fullName: "ava/old", branch: "main"), token: "previous")

private func reply(_ request: URLRequest) -> GitHubClient.Response {
  let payload = request.url?.path == "/user/repos" ? "[\(repoJSON)]" : repoJSON
  return .init(status: 200, data: Data(payload.utf8))
}

struct RepositorySetupTests {
  @Test func selectionIsExplicitAndCanReuseSavedToken() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    let client = GitHubClient { request in
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
      #expect(request.httpMethod == "GET")
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client)
    let choices = try await service.discover(token: "  fixture\n")
    let match = try #require(choices.initialSelection)
    #expect(try await store.read() == nil)
    #expect(try await service.connect(match, from: choices) == match)
    #expect(try await store.read()?.token == "fixture")
    let again = try await service.discover()
    #expect(again.repositories == [match])
    try await service.disconnect()
    await #expect(throws: CancellationError.self) { try await service.connect(match, from: again) }
    #expect(try await store.read() == nil)
  }

  @Test func failedOrCancelledChangePreservesAccount() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    try await store.store(original)
    let client = GitHubClient { request in
      if request.url?.path == "/user/repos" { return reply(request) }
      return .init(status: 401, data: Data())
    }
    let service = InboxService(keychain: store, client: client)
    let choices = try await service.discover(token: "new")
    let match = try #require(choices.initialSelection)
    await #expect(throws: CaptureFailure.authentication) {
      try await service.connect(match, from: choices)
    }
    await service.cancelDiscovery()
    await #expect(throws: CancellationError.self) {
      try await service.connect(match, from: choices)
    }
    #expect(try await store.read()?.repository == original.repository)
    #expect(try await store.read()?.token == "previous")
    try await store.remove()
  }

  @Test(arguments: [true, false]) func laterTokenSupersedesSlowDiscovery(staleFailure: Bool)
    async throws
  {
    let store = AccountKeychain(service: "test-\(UUID())")
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    let client = GitHubClient { request in
      if request.value(forHTTPHeaderField: "Authorization") == "Bearer first" {
        signal.yield()
        for await _ in resume { break }
        if staleFailure { return .init(status: 401, data: Data()) }
      }
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client)
    let task = Task { try await service.discover(token: "first") }
    for await _ in started { break }
    let latest = try await service.discover(token: "second")
    release.finish()
    await #expect(throws: CancellationError.self) { try await task.value }
    let chosen = try #require(latest.initialSelection)
    _ = try await service.connect(chosen, from: latest)
    #expect(try await store.read()?.token == "second")
    try await store.remove()
  }

  @Test(arguments: [true, false]) func doubleConnectDoesNotStartAnotherRequest(staleFailure: Bool)
    async throws
  {
    let store = AccountKeychain(service: "test-\(UUID())")
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    let client = GitHubClient { request in
      if request.url?.path != "/user/repos" {
        signal.yield()
        for await _ in resume { break }
        if staleFailure { return .init(status: 401, data: Data()) }
      }
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client)
    let choices = try await service.discover(token: "candidate")
    let chosen = try #require(choices.initialSelection)
    let task = Task { try await service.connect(chosen, from: choices) }
    for await _ in started { break }
    await #expect(throws: CancellationError.self) {
      try await service.connect(chosen, from: choices)
    }
    try await service.disconnect()
    release.finish()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try await store.read() == nil)
  }
}

extension RepositorySetupTests {
  @Test(arguments: [0, 2]) func noAutomaticChoiceForEmptyOrMultiple(count: Int) async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    let client = GitHubClient { _ in
      let second = repoJSON.replacingOccurrences(of: "ava/notes", with: "team/notes")
        .replacingOccurrences(of: "7", with: "8")
      let data = count == 0 ? "[]" : "[\(repoJSON),\(second)]"
      return .init(status: 200, data: Data(data.utf8))
    }
    let service = InboxService(keychain: store, client: client)
    let choices = try await service.discover(token: "fixture")
    #expect(choices.repositories.count == count)
    #expect(choices.initialSelection == nil)
    await #expect(throws: CancellationError.self) {
      try await service.connect(original.repository, from: choices)
    }
    #expect(try await store.read() == nil)
  }
}

extension RepositorySetupTests {
  @MainActor @Test func failedRecheckReplacesVerifiedStatus() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let service = InboxService(keychain: store, client: GitHubClient { reply($0) })
    let setup = RepositorySetup(repository: repo, service: service)
    await setup.checkConnection()
    #expect(setup.verified == repo)
    try await store.remove()
    await setup.checkConnection()
    #expect(setup.verified == nil)
    #expect(setup.error != nil)
    #expect(setup.repository == repo)
  }

  @Test func connectionCheckIsReadOnlyAndRejectsLateSuccess() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let client = GitHubClient { request in
      #expect(request.httpMethod == "GET")
      #expect(request.url?.path == "/repos/ava/notes")
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client)
    #expect(try await service.checkConnection(repo) == repo)
    #expect(try await store.read()?.token == "fixture")
    let delayed = InboxService(
      keychain: store,
      client: GitHubClient { request in
        try await store.remove()
        return reply(request)
      })
    await #expect(throws: CaptureFailure.destinationChanged) {
      try await delayed.checkConnection(repo)
    }
    #expect(try await store.read() == nil)
  }

  @MainActor @Test func historyRetryReconcilesOpenEditorBeforeClear() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let queue = CaptureQueue(directory: folder)
    let session = SaveSession { note, _ in
      do { try queue.enqueue(note) } catch { return .failed(.storage) }
      return .queued
    }
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    await session.save(Capture(text: "note"), to: repo)
    let note = try #require(session.note)
    let claim = try #require(try queue.claim(note.id, now: Date()))
    _ = try queue.finish(claim, outcome: .unconfirmed)
    let store = AccountKeychain(service: "test-\(UUID())")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let service = InboxService(
      keychain: store,
      client: GitHubClient { request in
        #expect(request.httpMethod == "GET")
        if request.url?.path == "/repos/ava/notes" { return reply(request) }
        let file = """
          {"type":"file","encoding":"base64","path":"\(note.path)","content":"\(note.bytes.base64EncodedString())"}
          """
        return .init(status: 200, data: Data(file.utf8))
      }, queue: queue)
    let history = CaptureHistory(service: service)
    await history.reload(session)
    #expect(history.items.first?.state == .unconfirmed)
    await history.retry(note.id, session: session)
    #expect(history.items.first?.state == .saved)
    await history.clear(session)
    #expect(history.items.isEmpty)
    #expect(session.state == .finished(.saved(commit: nil)))
    await session.retry()
    #expect(try queue.entries().isEmpty)
    try await store.remove()
  }
}

extension RepositorySetupTests {
  @MainActor @Test(arguments: [true, false])
  func manualRetryJoinsAutomaticUpload(activateWhileBusy: Bool) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let queue = CaptureQueue(directory: folder)
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    let store = AccountKeychain(service: "test-\(UUID())")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let note = try InboxNote(capture: Capture(text: "same"), repository: repo)
    try queue.enqueue(note)
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (events, release) = AsyncStream<Void>.makeStream()
    actor Writes {
      var paths: [String] = []
      func add(_ path: String) { paths.append(path) }
    }
    let writes = Writes()
    let client = GitHubClient { request in
      guard request.httpMethod == "PUT" else { return reply(request) }
      await writes.add(request.url?.path ?? "")
      signal.yield()
      for await _ in events { break }
      let file = """
        {"content":{"path":"\(note.path)"},"commit":{"sha":"\(String(repeating:"a",count:40))"}}
        """
      return .init(status: 201, data: Data(file.utf8))
    }
    let service = InboxService(keychain: store, client: client, queue: queue)
    let history = CaptureHistory(service: service)
    let session = SaveSession { _, _ in .unconfirmed }
    let editor = CaptureEditor(service: service)
    let recovery = Task { await editor.resumeUploads(onActivation: true) }
    for await _ in started { break }
    #expect(editor.uploads.title == "Uploading 1 capture")
    // A second process can queue another capture while the first PUT is suspended.
    let other = try InboxNote(capture: Capture(text: "another"), repository: repo)
    try CaptureQueue(directory: folder).enqueue(other)
    await editor.resumeUploads(onActivation: false)
    #expect(editor.uploads.title == "Uploading 1 capture")
    #expect(editor.uploads.detail == "Keep Uplink open.  1 waiting")
    let claimed = try #require(try queue.claim(other.id, now: Date()))
    #expect(try queue.finish(claimed, outcome: .failed(.authentication)))
    await editor.resumeUploads(onActivation: activateWhileBusy)
    #expect(editor.uploads.title == "1 capture needs attention")
    #expect(editor.uploads.detail == "1 uploading")
    let retry = Task { await history.retry(note.id, session: session) }
    while !history.retrying.contains(note.id) { await Task.yield() }
    release.finish()
    await recovery.value
    #expect(editor.uploads.title == "1 capture needs attention")
    await retry.value
    #expect(await writes.paths == ["/repos/ava/notes/contents/" + note.path])
    #expect(history.items.first { $0.id == note.id }?.state == .saved)
    #expect(history.items.first { $0.id == other.id }?.state == .paused)
    try await store.remove()
    await editor.resumeUploads(onActivation: false)
    #expect(
      try queue.entry(other.id).reason == (activateWhileBusy ? .unconfigured : .authentication))
    #expect(try queue.entry(other.id).attempts == (activateWhileBusy ? 2 : 1))
    await editor.resumeUploads(onActivation: false)
    #expect(try queue.entry(other.id).attempts == (activateWhileBusy ? 2 : 1))
  }
}
