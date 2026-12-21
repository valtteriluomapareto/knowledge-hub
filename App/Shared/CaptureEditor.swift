import Foundation
import KnowledgeHubCore
import Observation

@MainActor @Observable
final class CaptureEditor {
  private let original: Capture
  var draft: Capture
  var edited: Bool { draft.text != original.text || draft.comment != original.comment }
  private(set) var session: SaveSession
  private(set) var repository: Repository?
  private(set) var readError = false
  private let service: InboxService

  init(draft: Capture = Capture(), service: InboxService = .shared) {
    original = draft
    self.draft = draft
    self.service = service
    session = SaveSession { await service.submit($0, recheck: $1) }
  }

  /// A pending save always refers to its original destination, even after settings change.
  var destination: Repository? { session.note?.repository ?? repository }

  var canSave: Bool {
    session.state == .ready && repository != nil
      && (draft.attachment != nil
        || !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }

  func refresh() async {
    do {
      let current = try await service.destination()
      guard !Task.isCancelled else { return }
      repository = current
      readError = false
    } catch {
      guard !Task.isCancelled else { return }
      repository = nil
      readError = true
    }
  }

  func save() async {
    guard canSave, let repository else { return }
    await session.save(draft, to: repository)
  }

  func startOver() {
    guard case .finished = session.state else { return }
    session = SaveSession { [service] in await service.submit($0, recheck: $1) }
    draft = Capture()
  }
}
