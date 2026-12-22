import Foundation
@testable import KnowledgeHubCore
import Testing
@testable import KnowledgeHub

@MainActor
struct SaveSessionTests {
  let repo = Repository(id: 1, fullName: "person/notes", branch: "main")

  @Test func sameAttemptAndSingleSubmission() async {
    var notes: [InboxNote] = []
    let session = SaveSession { note, recheck in
      notes.append(note)
      return recheck ? .saved(commit: nil) : .unconfirmed
    }
    let draft = Capture(text: "link")
    await session.save(draft, to: repo)
    #expect(session.state == .finished(.unconfirmed))
    await session.retry()
    await session.retry()
    await session.save(draft, to: repo)
    #expect(notes.count == 2)
    #expect(notes.first?.bytes == notes.last?.bytes)
    #expect(notes.first?.path == notes.last?.path)
    #expect(session.state == .finished(.saved(commit: nil)))
  }

  @Test func doubleTapAndLateCallback() async {
    var calls = 0
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (release, finish) = AsyncStream<Void>.makeStream()
    let session = SaveSession { _, _ in
      calls += 1
      signal.yield()
      for await _ in release { break }
      return .saved(commit: nil)
    }
    let task = Task { await session.save(Capture(text: "first"), to: repo) }
    for await _ in started { break }
    await session.save(Capture(text: "second"), to: repo)
    #expect(calls == 1)
    session.cancel()
    finish.finish()
    await task.value
    #expect(session.announcement == nil)
    #expect(session.state == .finished(.unconfirmed))
  }
}

extension SaveSessionTests {
  @Test func invalidInputCanBeCorrectedBeforeSubmission() async {
    var count = 0
    let session = SaveSession { _, _ in
      count += 1
      return .saved(commit: nil)
    }
    await session.save(Capture(comment: "only"), to: repo)
    #expect(count == 0)
    #expect(session.note == nil)
    await session.save(Capture(text: "corrected"), to: repo)
    #expect(count == 1)
    #expect(session.state == .finished(.saved(commit: nil)))
  }

  @Test func offlineRetryCannotDisproveEarlierSave() async {
    var notes: [InboxNote] = []
    let session = SaveSession { note, _ in
      notes.append(note)
      switch notes.count {
      case 1: return .unconfirmed
      case 2: return .failed(.offline)
      default: return .saved(commit: nil)
      }
    }
    await session.save(Capture(text: "bike"), to: repo)
    await session.retry()
    #expect(session.state == .finished(.unconfirmed))
    await session.retry()
    #expect(session.state == .finished(.saved(commit: nil)))
    #expect(notes.count == 3)
    #expect(Set(notes.map(\.bytes)).count == 1)
  }
}

extension SaveSessionTests {
  @Test func cancelledBeforePersistenceCanEnqueueAgain() async {
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (events, release) = AsyncStream<Void>.makeStream()
    var submissions = 0
    let session = SaveSession { _, recheck in
      #expect(!recheck)
      submissions += 1
      if submissions == 1 {
        signal.yield()
        for await _ in events { break }
        return .failed(.storage)
      }
      return .queued
    }
    let task = Task { await session.save(Capture(text: "first"), to: repo) }
    for await _ in started { break }
    session.cancel()
    release.finish()
    await task.value
    #expect(session.state == .ready)
    #expect(session.note == nil)
    await session.save(Capture(text: "edited"), to: repo)
    #expect(session.state == .finished(.queued))
  }
}

extension SaveSessionTests {
  @Test func pauseAfterUncertainWriteKeepsOriginalWarning() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let queue = CaptureQueue(directory: directory)
    let session = SaveSession { note, _ in
      do { try queue.enqueue(note) } catch { return .failed(.storage) }
      return .unconfirmed
    }
    await session.save(Capture(text: "lost reply"), to: repo)
    let id = try #require(session.note?.id)
    let interrupted = try #require(try queue.claim(id, now: .distantPast))
    #expect(try queue.finish(interrupted, outcome: .unconfirmed))
    _ = await queue.deliver(id, client: GitHubClient { _ in throw CaptureFailure.offline }) { nil }
    let original = try #require(session.announcement)
    session.reconcile(try queue.read(id))
    #expect(session.announcement == original)
    #expect(session.state == .finished(.unconfirmed))
    #expect(session.lastError == .unconfigured)
  }
}

extension SaveSessionTests {
  @Test func lowSpaceDuringUploadKeepsCommittedID() async throws {
    var ids = [UUID]()
    let session = SaveSession { note, recheck in
      ids.append(note.id)
      return recheck ? .saved(commit: nil) : .failed(.uploadStorage)
    }
    await session.save(Capture(text: "fixture"), to: repo)
    #expect(session.state == .finished(.failed(.uploadStorage)))
    await session.retry()
    #expect(ids.count == 2 && ids.first == ids.last)
    #expect(session.state == .finished(.saved(commit: nil)))
  }
}

extension SaveSessionTests {
  @Test func repairedConflictRetriesTheOriginalCaptureOnlyOnRequest() async throws {
    var attempts: [InboxNote] = []
    let session = SaveSession { note, recheck in
      attempts.append(note)
      return recheck ? .saved(commit: nil) : .conflict
    }
    await session.save(Capture(text: "preserve this"), to: repo)
    #expect(session.state == .finished(.conflict))
    #expect(attempts.count == 1)
    await session.retry()
    #expect(session.state == .finished(.saved(commit: nil)))
    #expect(attempts.count == 2)
    #expect(attempts.first?.id == attempts.last?.id)
    #expect(attempts.first?.bytes == attempts.last?.bytes)
  }
}

extension SaveSessionTests {
  @Test func explicitAttemptsProduceDistinctPrivateResults() async throws {
    let draft = Capture(text: "example body", comment: "example comment")
    let outcomes: [SaveOutcome] = [
      .failed(.storage), .failed(.storage), .queued, .queued, .conflict, .unconfirmed,
      .failed(.authentication), .saved(commit: "example"),
    ]
    var next = outcomes.makeIterator()
    let session = SaveSession { _, _ in next.next() ?? .failed(.unavailable) }
    await session.save(draft, to: repo)
    let first = try #require(session.announcement)
    #expect(first.text.contains("local copy"))
    await session.save(draft, to: repo)
    #expect(session.announcement?.text == first.text)
    #expect(session.announcement != first)

    await session.save(draft, to: repo)
    let queued = try #require(session.announcement)
    #expect(queued.text == "Queued on this iPhone")
    await session.retry()
    #expect(session.announcement != queued)
    #expect(session.announcement?.text == queued.text)
    await session.retry()
    #expect(session.announcement?.text == "File conflict")
    await session.retry()
    #expect(session.announcement?.text == "Save unconfirmed")
    await session.retry()
    #expect(session.announcement?.text == "Save unconfirmed")
    await session.retry()
    let saved = try #require(session.announcement)
    #expect(saved.text == "Saved to GitHub")
    await session.retry()
    #expect(session.announcement == saved)
  }
}

extension SaveSessionTests {
  @Test func pendingResultIsSupersededWhenRetryIsCancelled() async throws {
    let session = SaveSession { _, retry in
      if retry { withUnsafeCurrentTask { $0?.cancel() } }
      return .queued
    }
    await session.save(Capture(text: "example"), to: repo)
    #expect(session.announcement != nil)
    await session.retry()
    #expect(session.announcement == nil)
  }
}

extension SaveSessionTests {
  @Test func onlyTheLatestVisibleAttemptSpeaksOnce() async throws {
    let session = SaveSession { _, _ in .queued }
    await session.save(Capture(text: "example"), to: repo)
    #expect(session.announcement?.take(ifVisible: false) == nil)
    await session.retry()
    let latest = try #require(session.announcement)
    #expect(latest.take(ifVisible: false) == nil)
    #expect(latest.take(ifVisible: true) == "Queued on this iPhone")
    #expect(latest.take(ifVisible: false) == nil)
    #expect(latest.take(ifVisible: true) == nil)
    await session.retry()
    #expect(session.announcement?.take(ifVisible: true) == "Queued on this iPhone")
  }
}
