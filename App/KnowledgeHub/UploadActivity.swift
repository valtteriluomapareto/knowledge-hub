import BackgroundTasks
import KnowledgeHubCore
import UIKit

/// Each capture contributes 100 units. Only a confirmed note earns its last unit.
struct UploadProgress {
  private var pending: [UUID: Int] = [:]
  private(set) var saved = 0
  private var incomplete: [UUID: Int] = [:]
  var interrupted: Int { incomplete.count }

  var total: Int { saved + interrupted + pending.count }
  var completed: Int { saved * 100 + pending.values.reduce(0, +) + incomplete.values.reduce(0, +) }
  var finished: Bool { pending.isEmpty }
  var subtitle: String {
    "\(saved) of \(total) saved" + (interrupted == 0 ? "" : " · Check History")
  }

  mutating func begin(_ id: UUID) { pending[id] = incomplete.removeValue(forKey: id) ?? 0 }

  mutating func update(_ id: UUID, percent: Int) {
    guard let previous = pending[id], percent > previous else { return }
    pending[id] = min(99, percent)
  }

  mutating func finish(_ id: UUID, outcome: SaveOutcome) {
    guard let percent = pending.removeValue(forKey: id) else { return }
    if case .saved = outcome { saved += 1 } else { incomplete[id] = percent }
  }
}

/// One system Live Activity for overlapping uploads. The system sees counts only.
@MainActor
final class UploadActivity {
  static let shared = UploadActivity()
  private var progress = UploadProgress()
  private var cancellations: [UUID: @Sendable () -> Void] = [:]
  private var grace: UIBackgroundTaskIdentifier = .invalid
  private var continued: BGTask?
  private var requested = false
  private var registered = false
  private let identifier = (Bundle.main.bundleIdentifier ?? "") + ".upload.active"

  func register() {
    guard #available(iOS 26, *), !registered else { return }
    registered = BGTaskScheduler.shared.register(
      forTaskWithIdentifier: identifier, using: .main
    ) { task in
      // The scheduler delivers this non-Sendable object exclusively on the main queue.
      nonisolated(unsafe) let delivered = task
      MainActor.assumeIsolated { UploadActivity.shared.accept(delivered) }
    }
  }

  func begin(_ id: UUID, userInitiated: Bool, cancel: @escaping @Sendable () -> Void) {
    if progress.finished {
      progress = UploadProgress()
      // Covers older iOS versions, submission failures and the gap before launch.
      grace = UIApplication.shared.beginBackgroundTask(withName: "Uplink upload") { [weak self] in
        self?.expire()
      }
    }
    progress.begin(id)
    cancellations[id] = cancel
    if #available(iOS 26, *), registered, !requested, userInitiated,
      UIApplication.shared.applicationState == .active
    {
      let request = BGContinuedProcessingTaskRequest(
        identifier: identifier, title: "Uploading to GitHub", subtitle: progress.subtitle)
      request.strategy = .fail
      do {
        try BGTaskScheduler.shared.submit(request)
        requested = true
      } catch {
        // Keep the finite assertion. The durable queue recovers unfinished work.
      }
    }
    publish()
  }

  @available(iOS 26, *)
  private func accept(_ task: BGTask) {
    guard let task = task as? BGContinuedProcessingTask, requested, !progress.finished,
      continued == nil
    else {
      task.setTaskCompleted(success: false)
      return
    }
    continued = task
    let identity = ObjectIdentifier(task)
    task.expirationHandler = { [weak self] in
      Task { @MainActor in
        guard let self, let active = self.continued, ObjectIdentifier(active) == identity else {
          return
        }
        self.expire()
      }
    }
    publish()
    endGrace()
  }

  func update(_ id: UUID, percent: Int) {
    let previous = progress.completed
    progress.update(id, percent: percent)
    if progress.completed != previous { publish() }
  }

  func finish(_ id: UUID, outcome: SaveOutcome) {
    guard cancellations.removeValue(forKey: id) != nil else { return }
    progress.finish(id, outcome: outcome)
    publish()
    if progress.finished { end(success: progress.interrupted == 0) }
  }

  private func publish() {
    guard #available(iOS 26, *), let task = continued as? BGContinuedProcessingTask else { return }
    task.progress.totalUnitCount = Int64(progress.total * 100)
    task.progress.completedUnitCount = Int64(progress.completed)
    if task.subtitle != progress.subtitle {
      task.updateTitle(task.title, subtitle: progress.subtitle)
    }
  }

  private func expire() {
    for cancel in cancellations.values { cancel() }
    end(success: false)
  }

  private func end(success: Bool) {
    if let continued {
      continued.expirationHandler = nil
      continued.setTaskCompleted(success: success)
      self.continued = nil
    } else if requested {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
    requested = false
    endGrace()
  }

  private func endGrace() {
    if grace != .invalid {
      UIApplication.shared.endBackgroundTask(grace)
      grace = .invalid
    }
  }
}
