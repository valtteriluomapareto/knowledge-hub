import SwiftUI

/// Rechecking is an explicit action because it may upload missing content.
struct ConflictCheck: View {
  let busy: Bool
  let retry: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(
        busy
          ? "Checking the original paths in GitHub. Keep Uplink open."
          : "Automatic retries have stopped. Checking can upload missing files. A different file is never overwritten."
      )
      .font(.subheadline).foregroundStyle(Hub.muted)
      MainAction(
        title: busy ? "Checking…" : "Check and retry", icon: "arrow.clockwise", busy: busy,
        action: retry)
    }
  }

  static let guidance =
    "Move the different file aside in GitHub or restore the matching file at the original path."
}
