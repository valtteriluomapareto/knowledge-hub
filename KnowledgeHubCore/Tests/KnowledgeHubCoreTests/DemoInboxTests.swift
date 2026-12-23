import Foundation
@testable import KnowledgeHubCore
import Testing

struct DemoInboxTests {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  var folder: URL { root.appending(path: "Demo") }
  var live: CaptureQueue { CaptureQueue(directory: root.appending(path: "Captures")) }
  let repo = Repository(id: 1, fullName: "example/notes", branch: "main")
  let manager = FileManager.default

  @Test func sessionIsTheOnlyAuthorityForWrites() throws {
    defer { try? manager.removeItem(at: root) }
    #expect(try DemoInbox.current(in: folder) == nil)
    let original = try DemoInbox.start(in: folder)
    #expect(throws: CaptureFailure.storage) { try DemoInbox.start(in: folder) }
    let share = try #require(try DemoInbox.current(in: folder))
    let source = root.appending(path: "sample.csv")
    try Data("a,b".utf8).write(to: source)
    let staged = try share.queue.stage(source, as: .file)
    let note = try InboxNote(capture: Capture(text: "Late"), repository: DemoInbox.repository)
    try original.end()
    let fresh = try DemoInbox.start(in: folder)
    #expect(!manager.fileExists(atPath: staged.url.path))
    #expect(throws: CaptureFailure.storage) { try share.queue.stage(source, as: .file) }
    #expect(throws: CaptureFailure.storage) { try share.queue.enqueue(note) }
    #expect(throws: CaptureFailure.storage) { try share.setOffline(true) }
    #expect(throws: CaptureFailure.storage) { try share.end() }
    #expect(!manager.fileExists(atPath: original.queue.directory.path))
    #expect(try !fresh.isOffline())
    #expect(try fresh.queue.entries().isEmpty)
    try fresh.end()
    #expect(try DemoInbox.current(in: folder) == nil)
  }

  @Test func ambiguousOrInvalidSessionFailsClosed() throws {
    defer { try? manager.removeItem(at: root) }
    _ = try DemoInbox.start(in: folder)
    try Data().write(to: folder.appending(path: "unexpected"))
    #expect(throws: CaptureFailure.storage) { try DemoInbox.current(in: folder) }
    #expect(throws: CaptureFailure.storage) { try DemoInbox.start(in: folder) }
  }

  @Test func savedContentSurvivesCleanupAndStaysInsideItsOwnQueue() async throws {
    defer { try? manager.removeItem(at: root) }
    let inbox = try DemoInbox.start(in: folder)
    let source = root.appending(path: "example.csv")
    let data = Data("a,b".utf8)
    try data.write(to: source)
    let draft = try live.stage(source, as: .file)
    let file = try inbox.queue.stage(source, as: .file)
    let note = try InboxNote(
      capture: Capture(comment: "Sample", attachment: file),
      repository: DemoInbox.repository)
    #expect(throws: CaptureFailure.destinationChanged) { try live.enqueue(note) }
    #expect(throws: CaptureFailure.storage) {
      try live.enqueue(InboxNote(capture: Capture(attachment: file), repository: repo))
    }
    #expect(throws: CaptureFailure.storage) {
      try inbox.queue.enqueue(
        InboxNote(capture: Capture(attachment: draft), repository: DemoInbox.repository))
    }
    try inbox.queue.enqueue(note)
    let result = await inbox.queue.deliver(
      note.id,
      client: GitHubClient { _ in
        Issue.record("Unexpected network access")
        throw CaptureFailure.accessDenied
      }
    ) {
      Issue.record("Unexpected credential access")
      return nil
    }
    #expect(result == .failed(.destinationChanged))
    #expect(try inbox.save(note.id) == .saved(commit: nil))
    try inbox.queue.cleanAbandonedFiles { _ in .distantPast }
    let reopened = try #require(try DemoInbox.current(in: folder))
    #expect(try reopened.queue.entry(note.id).bytes == nil)
    #expect(try reopened.markdown(note.id) == String(decoding: note.bytes, as: UTF8.self))
    let payload = reopened.queue.payload(note.id)
    #expect(try Data(contentsOf: payload) == data)
    try reopened.queue.clearCompleted(ids: [note.id])
    #expect(!manager.fileExists(atPath: payload.path))
    #expect(try reopened.queue.entries().isEmpty)
    try reopened.end()
    #expect(try Data(contentsOf: draft.url) == data)
  }
}
