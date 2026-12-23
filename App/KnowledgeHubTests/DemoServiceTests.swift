import Foundation
@testable import KnowledgeHub
@testable import KnowledgeHubCore
import Testing
import UniformTypeIdentifiers

private struct DemoAccount: AccountStore {
  var readAllowed = false
  var account: GitHubAccount?
  func read() throws -> GitHubAccount? {
    if !readAllowed { Issue.record("Demo read a real credential") }
    return account
  }
  func store(_ account: GitHubAccount, ifCurrent: @Sendable () throws -> Void) throws {
    Issue.record("Demo wrote a credential")
  }
  func remove() throws { Issue.record("Demo removed a credential") }
}

@MainActor
struct DemoServiceTests {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  let repo = Repository(id: 1, fullName: "example/notes", branch: "main")
  var folder: URL { root.appending(path: "Demo") }
  var live: CaptureQueue { CaptureQueue(directory: root.appending(path: "Captures")) }

  private func service(_ inbox: DemoInbox, share: Bool = false) -> InboxService {
    InboxService(
      keychain: DemoAccount(),
      client: GitHubClient { _ in
        Issue.record("Demo contacted GitHub")
        throw CaptureFailure.accessDenied
      }, queue: live, fromExtension: share, demo: inbox)
  }

  @Test func onlyDisconnectedAppMayEnterAndNoCredentialsDuringDemo() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DemoAccount(
      readAllowed: true, account: GitHubAccount(repository: repo, token: "fixture"))
    let connected = InboxService(keychain: store, queue: live)
    await #expect(throws: CaptureFailure.destinationChanged) {
      try await connected.startDemo(in: folder)
    }
    #expect(try InboxService.current(in: folder) === InboxService.shared)
    let app = InboxService(keychain: DemoAccount(readAllowed: true), queue: live)
    let started = try await app.startDemo(in: folder)
    let demo = try #require(started.demo)
    let isolated = service(demo)
    #expect(try await isolated.destination() == DemoInbox.repository)
    await #expect(throws: CaptureFailure.destinationChanged) {
      try await isolated.discover(token: "fixture")
    }
    await #expect(throws: CaptureFailure.destinationChanged) { try await isolated.disconnect() }
    await #expect(throws: CaptureFailure.destinationChanged) {
      try await isolated.checkConnection(repo)
    }
    try demo.end()
    #expect(try await connected.destination() == repo)
  }

  @Test func demoSavesAndOfflineRetryAreVisibleAcrossProcesses() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let pending = try InboxNote(capture: Capture(text: "Keep me"), repository: repo)
    try live.enqueue(pending)
    let demo = try DemoInbox.start(in: folder)
    let editor = CaptureEditor(service: service(demo))
    await editor.refresh()
    editor.draft.text = "A reading list"
    await editor.save()
    #expect(editor.session.announcement?.text == "Saved to demo inbox")
    editor.startOver()
    #expect(editor.session.state == .ready)
    try demo.setOffline(true)
    let share = service(try #require(try DemoInbox.current(in: folder)), share: true)
    let source = try #require(URL(string: "https://example.org/article"))
    let capture = try await ShareInput.sharedCapture(
      [NSItemProvider(object: source as NSURL)], service: share)
    let sheet = CaptureEditor(draft: capture, service: share)
    await sheet.refresh()
    sheet.draft.comment = "Read tomorrow"
    await sheet.save()
    let id = try #require(sheet.session.note?.id)
    #expect(sheet.session.announcement?.text == "Queued in demo inbox")
    await editor.resumeUploads(onActivation: true)
    let history = CaptureHistory(service: editor.service)
    await history.reload(editor.session)
    #expect(history.items.count == 2)
    #expect(history.items.first { $0.id == id }?.state == .queued)
    try demo.setOffline(false)
    await history.retry(id, session: editor.session)
    #expect(history.announcement?.text == "Saved to demo inbox")
    let body = try demo.markdown(id)
    #expect(body.contains(source.absoluteString) && body.contains("Read tomorrow"))
    try demo.end()
    #expect(try live.read(pending.id).bytes == pending.bytes)
    #expect(try live.entries().count == 1)
  }

  @Test func shareQueuesLargeFileAndAppResumesLocally() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let demo = try DemoInbox.start(in: folder)
    let share = service(demo, share: true)
    let url = root.appending(path: "sample.bin")
    let data = Data(repeating: 65, count: 1_000_001)
    try data.write(to: url)
    let provider = NSItemProvider()
    provider.registerFileRepresentation(
      forTypeIdentifier: UTType.data.identifier, fileOptions: [], visibility: .all
    ) { done in
      done(url, false, nil)
      return nil
    }
    let capture = try await ShareInput.sharedCapture([provider], service: share)
    let note = try InboxNote(capture: capture, repository: DemoInbox.repository)
    #expect(await share.submit(note, recheck: false) == .queued)
    let app = service(try #require(try InboxService.current(in: folder).demo))
    await app.resume(onActivation: true)
    #expect(try await share.entry(note.id).state == .saved)
    #expect(try Data(contentsOf: demo.queue.payload(note.id)) == data)
    try demo.end()
    let next = try DemoInbox.start(in: folder)
    await share.resume(onActivation: true)
    #expect(await share.submit(note, recheck: false) == .failed(.storage))
    #expect(try next.queue.entries().isEmpty)
    #expect(try live.entries().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: demo.queue.directory.path))
  }

  @Test func clearOnlyDeletesNotesSelectedBeforeConfirmation() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let demo = try DemoInbox.start(in: folder)
    let app = service(demo)
    let editor = CaptureEditor(service: app)
    await editor.refresh()
    editor.draft.text = "Delete this one"
    await editor.save()
    let history = CaptureHistory(service: app)
    let share = service(demo, share: true)
    try demo.setOffline(true)
    let later = try InboxNote(
      capture: Capture(text: "Keep this one"), repository: DemoInbox.repository)
    #expect(await share.submit(later, recheck: false) == .queued)
    await history.reload(editor.session)
    let selected = history.savedIDs
    #expect(selected.count == 1)
    try demo.setOffline(false)
    await app.resume(onActivation: true)
    await history.reload(editor.session)
    #expect(history.savedIDs.count == 2)
    await history.clear(selected, session: editor.session, onDiscard: editor.discarded)
    #expect(editor.session.state == .ready)
    #expect(history.savedIDs == [later.id])
    #expect(try demo.markdown(later.id).contains("Keep this one"))
  }

  @Test func delayedFileProviderCannotRestoreADeletedDemo() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let demo = try DemoInbox.start(in: folder)
    let share = service(demo, share: true)
    let file = root.appending(path: "late.bin")
    try Data("late".utf8).write(to: file)
    let provider = NSItemProvider()
    let folder = self.folder
    provider.registerFileRepresentation(
      forTypeIdentifier: UTType.data.identifier, fileOptions: [], visibility: .all
    ) { done in
      do {
        try demo.end()
        _ = try DemoInbox.start(in: folder)
        done(file, false, nil)
      } catch {
        done(nil, false, error)
      }
      return nil
    }
    await #expect(throws: CaptureFailure.storage) {
      try await ShareInput.sharedCapture([provider], service: share)
    }
    let replacement = try #require(try DemoInbox.current(in: folder))
    #expect(try replacement.queue.entries().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: demo.queue.directory.path))
    #expect(try live.entries().isEmpty)
  }
}
