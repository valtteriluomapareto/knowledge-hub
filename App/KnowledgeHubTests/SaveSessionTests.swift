import Foundation
import KnowledgeHubCore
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
