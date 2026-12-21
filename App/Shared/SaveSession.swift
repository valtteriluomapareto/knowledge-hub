import Foundation
import KnowledgeHubCore
import Observation

/// One editor lifetime. The immutable note survives manual retries, never dismissal.
@MainActor @Observable
final class SaveSession {
  enum State: Equatable {
    case ready, saving, finished(SaveOutcome)
  }
  typealias Submit = @MainActor (InboxNote, Bool) async -> SaveOutcome

  private(set) var state = State.ready
  private(set) var note: InboxNote?
  private(set) var lastError: CaptureFailure?
  private let submit: Submit
  private var active: Task<SaveOutcome, Never>?

  init(submit: @escaping Submit) {
    self.submit = submit
  }

  func save(_ draft: Capture, to repository: Repository) async {
    guard state == .ready, !Task.isCancelled else { return }
    do {
      let snapshot = try InboxNote(capture: draft, repository: repository)
      note = snapshot
      await run(snapshot, recheck: false)
    } catch {
      // The user can correct validation errors before a snapshot exists.
      lastError = error as? CaptureFailure ?? .invalidCapture
    }
  }

  func retry() async {
    guard let note, !Task.isCancelled else { return }
    switch state {
    case .finished(.failed), .finished(.unconfirmed):
      await run(note, recheck: true)
    default: return
    }
  }

  func cancel() {
    guard state == .saving else { return }
    active?.cancel()
    active = nil
    state = .finished(.unconfirmed)
  }

  private func run(_ note: InboxNote, recheck: Bool) async {
    let wasUnconfirmed = state == .finished(.unconfirmed)
    lastError = nil
    state = .saving
    let task = Task { [submit] in await submit(note, recheck) }
    active = task
    let result = await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
    guard !task.isCancelled else {
      if active == task { cancel() }
      return
    }
    active = nil
    if case .failed(let reason) = result {
      lastError = reason
      // An unsuccessful check says nothing about a previous, possibly committed write.
      if wasUnconfirmed {
        state = .finished(.unconfirmed)
        return
      }
    }
    state = .finished(result)
  }
}
