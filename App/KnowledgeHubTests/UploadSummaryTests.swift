import Foundation
import Testing
@testable import KnowledgeHub
@testable import KnowledgeHubCore

@MainActor
struct UploadSummaryTests {
  @Test func priorityCountsAndLabels() {
    var summary = UploadSummary()
    #expect(summary.title == nil)
    let id = UUID()
    summary.update(id, state: .queued)
    #expect(summary.title == "1 capture waiting")
    summary.update(id, state: .uploading)
    #expect(summary.title == "Uploading 1 capture")
    #expect(summary.detail == "Keep your iPhone unlocked.")
    summary.update(UUID(), state: .saved)
    summary.update(UUID(), state: .queued)
    #expect(summary.detail == "Keep your iPhone unlocked.  1 waiting")
    for state in [QueueEntry.State.paused, .failed, .conflicted, .unconfirmed] {
      summary.update(UUID(), state: state)
    }
    #expect(summary.title == "4 captures need attention")
    #expect(summary.detail == "1 uploading · 1 waiting")
    summary.update(id, state: .saved)
    #expect(summary.detail == "1 waiting")
  }

  @Test func unreadableRecordsStillReachHistory() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let bad = dir.appending(path: UUID().uuidString + ".plist")
    try Data().write(to: bad)
    let queue = CaptureQueue(directory: dir)
    let service = InboxService(queue: queue)
    let editor = CaptureEditor(service: service)
    let history = CaptureHistory(service: service)
    await editor.resumeUploads(onActivation: false)
    #expect(editor.uploads.title != nil)
    #expect(editor.hasHistory)
    let note = try InboxNote(
      capture: Capture(text: "Example"),
      repository: Repository(id: 1, fullName: "person/notes", branch: "main"))
    try queue.enqueue(note)
    await history.reload(editor.session)
    #expect(history.items.map(\.id) == [note.id])
    #expect(history.failed)
    try FileManager.default.removeItem(at: bad)
    await history.reload(editor.session)
    #expect(!history.failed)
  }
}
