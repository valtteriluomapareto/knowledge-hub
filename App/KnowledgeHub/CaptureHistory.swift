import Foundation
import KnowledgeHubCore
import Observation

@MainActor @Observable
final class CaptureHistory {
  private(set) var announcement: ResultAnnouncement?
  private let service: InboxService
  var demo: DemoInbox? { service.demo }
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
      announcement = ResultAnnouncement(save: outcome, demo: demo != nil)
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

  // Snapshot at confirmation time. A share can finish while the dialog is open.
  var savedIDs: [UUID] { items.filter { $0.state == .saved }.map(\.id) }

  func clear(_ ids: [UUID], session: SaveSession, onDiscard: (UUID) -> Void = { _ in }) async {
    guard !clearing else { return }
    clearing = true
    defer { clearing = false }
    if let current = items.first(where: { $0.id == session.note?.id }), ids.contains(current.id) {
      session.reconcile(current)
    }
    do {
      try await service.clearCompleted(ids)
      if demo != nil, let id = session.note?.id, ids.contains(id) { onDiscard(id) }
      await reload(session)
    } catch {
      await reload(session)
      failed = true
    }
  }
}
