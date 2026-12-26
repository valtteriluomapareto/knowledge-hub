import KnowledgeHubCore
import SwiftUI

enum Hub {
  static let canvas = adaptive(0xF7F5EE, 0x17191C)
  static let panel = adaptive(0xFFFFFF, 0x282B30)
  static let ink = adaptive(0x25272A, 0xF7F5EE)
  static let muted = adaptive(0x5D6065, 0xBBC0C5)
  static let divider = adaptive(0xC9C8C0, 0x494D54)
  static let success = adaptive(0x17684E, 0x78DBB0)
  static let warning = adaptive(0xA33B16, 0xFFAB70)
  static let error = adaptive(0xAF2636, 0xFF949C)
  static let disabled = adaptive(0xE3E2DC, 0x33363B)
  static let path = Font.custom("Menlo", size: 13, relativeTo: .footnote)

  private static func adaptive(_ light: Int, _ dark: Int) -> Color {
    Color(
      uiColor: UIColor { traits in
        let rgb = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(
          red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
          blue: CGFloat(rgb & 255) / 255, alpha: 1)
      })
  }
}

extension View {
  func hubPanel(padding: CGFloat = 16) -> some View {
    self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
      .background(Hub.panel, in: RoundedRectangle(cornerRadius: 16))
  }
}

struct HubRule: View {
  var body: some View { Hub.divider.frame(height: 1).accessibilityHidden(true) }
}

struct HubPage<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    GeometryReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 0, content: content)
          .padding(.horizontal, 20)
          .padding(.bottom, 12)
          .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
      }
      .scrollDismissesKeyboard(.interactively)
    }
    .foregroundStyle(Hub.ink)
    .tint(Hub.ink)
    .buttonStyle(.plain)
  }
}

/// Keep navigation ahead of the scrolling content, including with the keyboard open.
struct SheetHeader: View {
  var title: String?
  var back = false
  let action: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      RoundButton(
        title: back ? "Back" : "Close", icon: back ? "chevron.left" : "xmark", action: action)
      Spacer(minLength: 0)
      if let title {
        Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.65)
          .accessibilityAddTraits(.isHeader)
      } else {
        Brand()
      }
      Spacer(minLength: 0)
      Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
    }
    .padding(.horizontal, 20).padding(.vertical, 10)
    .foregroundStyle(Hub.ink).buttonStyle(.plain)
  }
}

struct Brand: View {
  var display = false

  var body: some View {
    Image("Wordmark").resizable().scaledToFit().frame(maxWidth: display ? 248 : 100)
      .accessibilityLabel("Uplink")
  }
}

struct RoundButton: View {
  let title: String
  let icon: String
  let action: () -> Void
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 16))
        .foregroundStyle(enabled ? Hub.ink : Hub.muted)
        .frame(width: 44, height: 44).background(enabled ? Hub.panel : Hub.disabled, in: Circle())
    }
    .accessibilityLabel(title)
    .accessibilityShowsLargeContentViewer { Label(title, systemImage: icon) }
  }
}

struct MainAction: View {
  @Environment(\.isEnabled) private var enabled
  let title: String
  var icon: String?
  var busy = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        if busy {
          ProgressView().tint(Hub.canvas)
        } else if let icon {
          Image(systemName: icon)
        }
        Text(title).font(.headline)
      }
      .foregroundStyle(enabled || busy ? Hub.canvas : Hub.muted)
      .padding(12)
      .frame(maxWidth: .infinity, minHeight: 56)
      .background(enabled || busy ? Hub.ink : Hub.disabled, in: RoundedRectangle(cornerRadius: 12))
    }.buttonStyle(PrimaryStyle()).disabled(busy)
  }

  private struct PrimaryStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
  }
}

extension Repository {
  var displayName: String { fullName.replacingOccurrences(of: "/", with: " / ") }
}

struct RepositoryLabel: View {
  let repository: Repository
  var compact = false

  var body: some View {
    HStack(spacing: compact ? 8 : 12) {
      Image(systemName: "lock").font(compact ? .footnote : .body)
      let layout =
        compact
        ? AnyLayout(HStackLayout(spacing: 8))
        : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      layout {
        Text(verbatim: repository.displayName).font(
          compact ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
        Text(verbatim: repository.branch + " / inbox").font(Hub.path).foregroundStyle(Hub.muted)
      }
      if !compact { Spacer(minLength: 0) }
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }
}

extension CaptureFailure {
  var inlineMessage: String {
    self == .storage
      ? "Couldn’t keep a local copy. Keep this draft open, free up space and try again."
      : message
  }

  var message: String {
    switch self {
    case .invalidAttachment:
      "Choose a nonempty file that your iPhone can read. You can also share a web link or selected text."
    case .multipleAttachments: "Select up to \(Capture.maximumFiles) files without other items."
    case .attachmentTooLarge: "Choose a file up to 10 MB (10,000,000 bytes)."
    case .missingAttachment:
      "The original file is unavailable. Restore the matching attachment in GitHub, then check again."
    case .uploadStorage: "Your capture is on this device. Free up space and retry the upload."
    case .storage: "Couldn’t keep a local copy. Check device storage and try again."
    case .linkCredentials: "Remove the username or password from the link before saving."
    case .invalidCapture: "Add a link or text before saving."
    case .tooLarge: "This note is too large. Shorten it to less than 1 MB."
    case .invalidSettings: "Check the repository and token in Uplink Settings."
    case .authentication: "GitHub rejected your token. Check that it’s complete and hasn’t expired."
    case .repositoryNotFound:
      "GitHub returned 404. The repository may be missing or your token may lack access."
    case .accessDenied:
      "Check repository access and the token’s Contents read and write permission."
    case .unconfigured: "Open Uplink to connect a private repository."
    case .keychain: "Can’t access Keychain. Unlock your iPhone and try again."
    case .unsafeDestination: "This repository is no longer available as a private destination."
    case .destinationChanged:
      "The repository or its default branch changed. In Settings, use Change repository to choose the original, even if it has a new name."
    case .offline: "Check your internet connection and try again."
    case .rateLimited: "GitHub is limiting requests. Try again later."
    case .unavailable: "Check that GitHub and the repository are available, then try again."
    case .rejected: "GitHub rejected the request. Check write access and branch rules."
    }
  }
}
