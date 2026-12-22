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

  @discardableResult
  func reload(_ session: SaveSession) async -> [QueueEntry]? {
    defer { loaded = true }
    do {
      let snapshot = try await service.snapshot()
      items = snapshot.entries
      if let current = items.first(where: { $0.id == session.note?.id }) {
        session.reconcile(current)
      }
      failed = snapshot.hasUnreadable
      return items
    } catch {
      failed = true
      return nil
    }
  }

  func retry(_ id: UUID, session: SaveSession) async {
    guard retrying.insert(id).inserted else { return }
    defer { retrying.remove(id) }
    announcement = nil
    _ = await service.deliver(id)
    let fresh = await reload(session)
    guard !Task.isCancelled else { return }
    if let outcome = fresh?.first(where: { $0.id == id })?.presentedOutcome {
      announcement = ResultAnnouncement(save: outcome)
    } else if failed {
      announcement = ResultAnnouncement(text: "Couldn’t update history")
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
