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
  private var delivered: Repository?
  /// The queue record can follow a renamed repository. The submitted note cannot.
  var destination: Repository? { delivered ?? note?.repository }
  private(set) var lastError: CaptureFailure?
  private let submit: Submit
  private let readEntry: ((UUID) async throws -> QueueEntry)?
  private var active: Task<SaveOutcome, Never>?

  convenience init(service: InboxService) {
    self.init(readEntry: { try await service.entry($0) }) {
      await service.submit($0, recheck: $1)
    }
  }

  init(readEntry: ((UUID) async throws -> QueueEntry)? = nil, submit: @escaping Submit) {
    self.readEntry = readEntry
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
    apply(entry)
  }

  private func apply(_ entry: QueueEntry) {
    lastError = entry.reason
    delivered = entry.repository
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
    // The durable entry carries the reason and any uncertainty together.
    // Read one entry before showing a result, including in the share extension.
    if case .saved = result {
      if let entry = try? await readEntry?(note.id) { delivered = entry.repository }
      state = .finished(result)
      return
    }
    if let readEntry {
      do {
        let entry = try await readEntry(note.id)
        if entry.state == .uploading {
          state = .finished(.unconfirmed)
        } else {
          apply(entry)
        }
      } catch {
        // Enqueue already succeeded. Never offer to create a fresh note here.
        state = .finished(.unconfirmed)
      }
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
