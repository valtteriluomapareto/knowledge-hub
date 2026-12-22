import KnowledgeHubCore
import SwiftUI

enum Hub {
  static let ink = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? .white : UIColor(red: 0.141, green: 0.122, blue: 0.129, alpha: 1)
    })
  static let muted = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? .lightGray : UIColor(red: 0.384, green: 0.373, blue: 0.392, alpha: 1)
    })
  static let orange = Color(red: 0.941, green: 0.337, blue: 0.157)
  static let panel = Color(uiColor: .secondarySystemBackground)
  static let success = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? .systemMint : UIColor(red: 0.09, green: 0.408, blue: 0.306, alpha: 1)
    })
  static let warning = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? .systemOrange : UIColor(red: 0.69, green: 0.22, blue: 0.05, alpha: 1)
    })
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

struct Brand: View {
  var body: some View {
    HStack(spacing: 6) {
      BrandMark()
      Text("Knowledge Hub").font(.headline.bold())
    }
  }
}

struct BrandMark: View {
  var body: some View {
    ZStack {
      Path { path in
        path.move(to: CGPoint(x: 7, y: 19))
        path.addLine(to: CGPoint(x: 7, y: 23))
        path.addQuadCurve(to: CGPoint(x: 11, y: 27), control: CGPoint(x: 7, y: 27))
        path.addLine(to: CGPoint(x: 25, y: 27))
        path.addQuadCurve(to: CGPoint(x: 29, y: 23), control: CGPoint(x: 29, y: 27))
        path.addLine(to: CGPoint(x: 29, y: 19))
      }.stroke(style: StrokeStyle(lineWidth: 3.3, lineCap: .round))
      Image(systemName: "link").font(.system(size: 17, weight: .bold))
        .foregroundStyle(Hub.orange).offset(y: -5)
    }.frame(width: 36, height: 36).accessibilityHidden(true)
  }
}

struct RoundButton: View {
  let title: String
  let icon: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 18, weight: .medium))
        .frame(width: 44, height: 44).background(Hub.panel, in: Circle())
    }.accessibilityLabel(title)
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
      HStack(spacing: 10) {
        if busy {
          ProgressView().tint(Color(uiColor: .systemBackground))
        } else if let icon {
          Image(systemName: icon)
        }
        Text(title).font(.headline)
      }
      .foregroundStyle(enabled || busy ? Color(uiColor: .systemBackground) : Hub.muted)
      .padding(.horizontal, 16).padding(.vertical, 12)
      .frame(maxWidth: .infinity, minHeight: 56)
      .background(enabled || busy ? Hub.ink : Hub.panel, in: Capsule())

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
  var picker = false

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "lock").foregroundStyle(Hub.muted)
      VStack(alignment: .leading, spacing: picker ? 5 : 2) {
        Text(verbatim: repository.displayName).font(.callout.weight(.semibold))
        HStack(spacing: 5) {
          if picker { Image(systemName: "arrow.triangle.branch") }
          Text(verbatim: repository.branch + (picker ? " / inbox/" : " / inbox"))
        }.font(.subheadline).foregroundStyle(Hub.muted)
      }
      Spacer(minLength: 0)
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }
}

extension CaptureFailure {
  var message: String {
    switch self {
    case .invalidAttachment:
      "Share a readable, nonempty file, a web link or selected text."
    case .multipleAttachments: "Select one file at a time."
    case .attachmentTooLarge: "Choose a file up to 10 MB (10,000,000 bytes)."
    case .missingAttachment:
      "The original file is unavailable. Restore the matching attachment in GitHub, then check again."
    case .uploadStorage: "Your capture is on this device. Free up space and retry the upload."
    case .storage: "Couldn’t keep a local copy. Check device storage and try again."
    case .invalidCapture: "Add a link or text before saving."
    case .tooLarge: "This note is too large. Shorten it to less than 1 MB."
    case .invalidSettings, .authentication: "Check that the token is complete and hasn’t expired."
    case .accessDenied:
      "Check repository access and the token’s Contents read and write permission."
    case .unconfigured: "Open Knowledge Hub to connect a private repository."
    case .keychain: "Can’t access Keychain. Unlock your iPhone and try again."
    case .unsafeDestination: "This repository is no longer available as a private destination."
    case .destinationChanged:
      "The repository or branch changed. Check the original destination in Settings."
    case .offline: "Check your internet connection and try again."
    case .rateLimited: "GitHub is limiting requests. Try again later."
    case .unavailable: "Check that GitHub and the repository are available, then try again."
    case .rejected: "GitHub rejected the request. Check write access and branch rules."
    }
  }
}
