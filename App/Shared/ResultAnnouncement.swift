import KnowledgeHubCore
import SwiftUI

/// A new explicit action can produce the same message as the preceding one.
struct ResultAnnouncement: Equatable {
  private let id = UUID()
  let text: String
}

extension ResultAnnouncement {
  init(save outcome: SaveOutcome) {
    switch outcome {
    case .saved: self.init(text: "Saved to GitHub")
    case .queued: self.init(text: "Queued on this iPhone")
    case .conflict: self.init(text: "File conflict")
    case .unconfirmed: self.init(text: "Save unconfirmed")
    case .failed(let reason): self.init(text: "Couldn’t save. " + reason.message)
    }
  }
}

extension View {
  func announceResult(_ result: ResultAnnouncement?, active: Bool) -> some View {
    onChange(of: result) { _, latest in
      guard active, let latest else { return }
      AccessibilityNotification.Announcement(latest.text).post()
    }
  }
}
