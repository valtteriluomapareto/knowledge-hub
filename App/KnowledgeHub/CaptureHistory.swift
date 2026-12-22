import Foundation
import KnowledgeHubCore
import Observation

@MainActor @Observable
final class CaptureHistory {
  private(set) var announcement: ResultAnnouncement?
  private let service: InboxService
  private(set) var items: [QueueEntry] = []
  private(set) var retrying: Set<UUID> = []
  private(set) var failed = false
  private(set) var clearing = false
  private(set) var loaded = false

  init(service: InboxService = .shared) { self.service = service }

  func reload(_ session: SaveSession) async {
    defer { loaded = true }
    do {
      let snapshot = try await service.snapshot()
      items = snapshot.entries
      if let current = items.first(where: { $0.id == session.note?.id }) {
        session.reconcile(current)
      }
      failed = snapshot.hasUnreadable
    } catch { failed = true }
  }

  func retry(_ id: UUID, session: SaveSession) async {
    guard retrying.insert(id).inserted else { return }
    defer { retrying.remove(id) }
    _ = await service.deliver(id)
    await reload(session)
    guard !Task.isCancelled else { return }
    if failed {
      announcement = ResultAnnouncement(text: "Couldn’t update history")
    } else if let outcome = items.first(where: { $0.id == id })?.presentedOutcome {
      announcement = ResultAnnouncement(save: outcome)
    }
  }

  func discard(_ selected: QueueEntry, session: SaveSession) async -> CaptureQueue.DiscardResult {
    guard retrying.insert(selected.id).inserted else { return .blocked }
    defer { retrying.remove(selected.id) }
    let removed = (try? await service.discard(selected)) ?? .blocked
    await reload(session)
    return removed
  }

  func clear(_ session: SaveSession) async {
    guard !clearing else { return }
    clearing = true
    defer { clearing = false }
    let receipts = items.filter { $0.state == .saved }
    if let current = receipts.first(where: { $0.id == session.note?.id }) {
      session.reconcile(current)
    }
    do {
      try await service.clearCompleted(receipts.map(\.id))
      await reload(session)
    } catch { failed = true }
  }
}
