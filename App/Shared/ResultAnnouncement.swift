import KnowledgeHubCore
import SwiftUI

/// A new explicit action can produce the same message as the preceding one.
final class ResultAnnouncement: Equatable {
  let text: String
  private var delivered = false

  init(text: String) { self.text = text }

  static func == (lhs: ResultAnnouncement, rhs: ResultAnnouncement) -> Bool { lhs === rhs }

  @MainActor func take(ifVisible visible: Bool) -> String? {
    guard visible, !delivered else { return nil }
    delivered = true
    return text
  }
}

extension ResultAnnouncement {
  convenience init(save outcome: SaveOutcome, demo: Bool = false) {
    switch outcome {
    case .saved: self.init(text: demo ? "Saved to demo inbox" : "Saved to GitHub")
    case .queued: self.init(text: demo ? "Queued in demo inbox" : "Queued on this iPhone")
    case .conflict: self.init(text: "File conflict")
    case .unconfirmed: self.init(text: "Save unconfirmed")
    case .failed(let reason): self.init(text: "Couldn’t save. " + reason.message)
    }
  }
}

extension View {
  func announceResult(_ result: ResultAnnouncement?, active: Bool) -> some View {
    onChange(of: active ? result : nil, initial: true) { _, _ in
      guard let text = result?.take(ifVisible: active) else { return }
      AccessibilityNotification.Announcement(text).post()
    }
  }
}
