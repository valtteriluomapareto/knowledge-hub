import Foundation
import KnowledgeHubCore
import Observation

/// Presents one editor attempt. The queue retains committed work across dismissals.
@MainActor @Observable
final class SaveSession {
  enum State: Equatable {
    case ready, saving, finished(SaveOutcome)
  }
  typealias Submit = @MainActor (InboxNote, Bool) async -> SaveOutcome

  private(set) var state = State.ready
  private(set) var checkingConflict = false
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

  func rejectLink(_ reason: CaptureFailure) {
    guard state == .ready else { return }
    lastError = reason
  }

  func retry() async {
    guard let note, !Task.isCancelled else { return }
    switch state {
    case .finished(.queued), .finished(.failed), .finished(.unconfirmed), .finished(.conflict):
      await run(note, recheck: true)
    default: return
    }
  }

  func reconcile(_ entry: QueueEntry) {
    guard entry.id == note?.id, case .finished = state else { return }
    lastError = entry.reason
    switch entry.state {
    case .saved: state = .finished(.saved(commit: nil))
    case .queued: state = .finished(.queued)
    case .conflicted: state = .finished(.conflict)
    case .paused, .failed:
      state = .finished(entry.uncertain ? .unconfirmed : .failed(entry.reason ?? .unavailable))
    case .unconfirmed: state = .finished(.unconfirmed)
    case .uploading: break
    }
  }

  func cancel() {
    guard state == .saving else { return }
    active?.cancel()
  }

  private func run(_ note: InboxNote, recheck: Bool) async {
    checkingConflict = state == .finished(.conflict)
    defer { checkingConflict = false }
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
    guard active == task else { return }
    active = nil
    if !recheck && result == .failed(.storage) {
      self.note = nil
      lastError = .storage
      state = .ready
      return
    }
    guard !task.isCancelled else {
      state = .finished(checkingConflict ? .conflict : .unconfirmed)
      return
    }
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
