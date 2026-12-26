import Foundation
import KnowledgeHubCore
import SwiftUI

struct UploadSummary {
  private var pending: [UUID: QueueEntry.State] = [:]
  var hasUnreadable = false

  mutating func update(_ id: UUID, state: QueueEntry.State) {
    pending[id] = state == .saved ? nil : state
  }

  private var uploading: Int { pending.values.count { $0 == .uploading } }
  private var waiting: Int { pending.values.count { $0 == .queued } }
  private var attention: Int { pending.count - uploading - waiting }

  var title: String? {
    if attention > 0 {
      return attention == 1 ? "1 capture needs attention" : "\(attention) captures need attention"
    }
    if hasUnreadable { return "Couldn’t read all captures" }
    if uploading > 0 {
      return uploading == 1 ? "Uploading 1 capture" : "Uploading \(uploading) captures"
    }
    if waiting > 0 { return waiting == 1 ? "1 capture waiting" : "\(waiting) captures waiting" }
    return nil
  }

  var detail: String {
    if attention == 0 && !hasUnreadable {
      guard uploading > 0 else { return "" }
      return "Keep your iPhone unlocked." + (waiting > 0 ? "  \(waiting) waiting" : "")
    }
    var parts: [String] = []
    if uploading > 0 { parts.append("\(uploading) uploading") }
    if waiting > 0 { parts.append("\(waiting) waiting") }
    if attention > 0 && hasUnreadable { parts.append("Couldn’t read all captures") }
    return parts.joined(separator: " · ")
  }

  var warning: Bool { attention > 0 || hasUnreadable }
  var icon: String {
    if warning { return "exclamationmark.triangle" }
    return uploading > 0 ? "square.and.arrow.up" : "clock"
  }
}

struct UploadStatusButton: View {
  let summary: UploadSummary
  let openHistory: () -> Void

  var body: some View {
    if let title = summary.title {
      Button(action: openHistory) {
        HStack(spacing: 12) {
          Image(systemName: summary.icon).font(.title3).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            if !summary.detail.isEmpty {
              Text(summary.detail).font(.footnote).foregroundStyle(Hub.muted)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Hub.muted)
            .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(summary.warning ? Hub.warning : Hub.ink)
        .hubPanel(padding: 12)
        .fixedSize(horizontal: false, vertical: true)
      }
      .accessibilityHint("Opens History")
    }
  }
}
