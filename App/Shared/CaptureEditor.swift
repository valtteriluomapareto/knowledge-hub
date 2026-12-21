import Foundation
import KnowledgeHubCore
import Observation

@MainActor @Observable
final class CaptureEditor {
  private let original: Capture
  var draft: Capture
  var edited: Bool {
    draft.text != original.text || draft.comment != original.comment
      || draft.attachment !== original.attachment
  }
  private(set) var session: SaveSession
  private(set) var repository: Repository?
  private(set) var readError = false
  let service: InboxService
  private(set) var loaded = false
  private(set) var hasHistory = false
  private(set) var picking: UUID?

  var needsSetup: Bool {
    loaded && !readError && repository == nil && session.state == .ready && !edited
      && picking == nil
  }

  var offersCopy: Bool {
    guard draft.attachment == nil else { return false }
    switch session.state {
    case .ready: return session.lastError != nil
    case .finished(.failed), .finished(.unconfirmed), .finished(.conflict): return true
    default: return false
    }
  }

  func beginPicking() -> UUID {
    let id = UUID()
    picking = id
    return id
  }

  func finishPicking(_ id: UUID, attachment: StagedAttachment?) {
    guard id == picking else { return }
    picking = nil
    guard session.state == .ready, let attachment else { return }
    replaceAttachment(attachment)
  }

  func removeAttachment() {
    guard session.state == .ready else { return }
    picking = nil
    replaceAttachment(nil)
  }

  private func replaceAttachment(_ file: StagedAttachment?) {
    draft = Capture(
      text: draft.text, comment: draft.comment, sourceURL: draft.sourceURL, attachment: file)
  }

  init(draft: Capture = Capture(), service: InboxService = .shared) {
    original = draft
    self.draft = draft
    self.service = service
    session = SaveSession { await service.submit($0, recheck: $1) }
  }

  /// A pending save always refers to its original destination, even after settings change.
  var destination: Repository? { session.note?.repository ?? repository }

  var canSave: Bool {
    session.state == .ready && picking == nil && repository != nil
      && (draft.attachment != nil
        || !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }

  func refresh() async {
    do {
      let current = try await service.destination()
      let history = current == nil ? (try? await service.entries().isEmpty) == false : false
      guard !Task.isCancelled else { return }
      loaded = true
      hasHistory = history
      repository = current
      readError = false
    } catch {
      guard !Task.isCancelled else { return }
      loaded = true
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
