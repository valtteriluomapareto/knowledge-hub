import KnowledgeHubCore
import SwiftUI

final class ShareViewController: UIViewController {
  private var loading: Task<Void, Never>?
  private var completed = false

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    let providers = items.flatMap { $0.attachments ?? [] }
    let fallback = items.compactMap { $0.attributedContentText?.string }.first
    let sheet = ShareSheet { [weak self] in self?.finish() }
    let host = UIHostingController(rootView: sheet)
    host.view.backgroundColor = .clear
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)

    loading = Task { [weak self, weak host] in
      let draft: Capture
      do {
        draft = try await ShareInput.capture(providers, fallback: fallback)
      } catch {
        guard !Task.isCancelled, self?.completed == false else { return }
        host?.rootView = ShareSheet(
          error: error as? CaptureFailure ?? .invalidAttachment, close: sheet.close)
        return
      }
      guard !Task.isCancelled, let self, !completed else { return }
      let editor = CaptureEditor(draft: draft)
      await editor.refresh()
      guard !Task.isCancelled, !completed else { return }
      host?.rootView = ShareSheet(editor: editor, close: sheet.close)
    }
  }

  private func finish() {
    guard !completed else { return }
    completed = true
    loading?.cancel()
    extensionContext?.completeRequest(returningItems: nil)
  }
}

private struct ShareSheet: View {
  var editor: CaptureEditor?
  var error: CaptureFailure?
  let close: () -> Void

  private var height: CGFloat {
    if editor?.needsSetup == true { return 455 }
    return switch editor?.session.state {
    case nil: error == nil ? 180 : 400
    case .finished(.saved): 370
    case .finished: 580
    default: 650
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      Capsule().fill(.tertiary).frame(width: 38, height: 5).padding(.top, 8)
      if let editor {
        CaptureView(editor: editor, close: close)
      } else {
        HStack {
          Brand()
          Spacer()
          RoundButton(title: "Close", icon: "xmark", action: close)
        }.padding(.horizontal, 20).padding(.top, 8)
        if let error {
          ScrollView {
            VStack(alignment: .leading, spacing: 16) {
              Label(
                error == .attachmentTooLarge
                  ? "File too large"
                  : error == .invalidAttachment ? "Couldn’t read file" : "Can’t share this item",
                systemImage: "exclamationmark.circle"
              ).font(
                .title2.bold())
              Text(
                error == .attachmentTooLarge
                  ? "The share sheet accepts up to 10 MB. For files up to 40 MB, enable Allow large attachments in Knowledge Hub Settings and use the paperclip in the app."
                  : error.message
              ).foregroundStyle(Hub.muted)
              MainAction(title: "Done", action: close)
            }.padding(20)
          }
        } else {
          ProgressView().frame(maxHeight: .infinity)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: height)
    .background {
      UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30)
        .fill(Color(uiColor: .systemBackground)).ignoresSafeArea(edges: .bottom)
    }
    .frame(maxHeight: .infinity, alignment: .bottom)
    .background(Color.black.opacity(0.18).ignoresSafeArea())
  }
}
