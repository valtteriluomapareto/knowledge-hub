import KnowledgeHubCore
import SwiftUI

final class ShareViewController: UIViewController {
  private var loading: Task<Void, Never>?
  private var completed = false
  private var editor: CaptureEditor?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    let providers = items.flatMap { $0.attachments ?? [] }
    let fallback = items.compactMap { $0.attributedContentText?.string }.first
    let sheet = ShareSheet(close: { [weak self] in self?.finish() })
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
      self.editor = editor
      await editor.refresh()
      guard !Task.isCancelled, !completed else { return }
      host?.rootView = ShareSheet(editor: editor, close: sheet.close) { [weak self] protect in
        self?.isModalInPresentation = protect
      }
    }
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    // The remote host can dismiss without setting isBeingDismissed.
    // Presenting another controller or cancelling a swipe is not a dismissal.
    guard !completed, presentedViewController == nil,
      transitionCoordinator?.isCancelled != true, editor?.protectShareDraft != true
    else { return }
    endShare()
  }

  private func endShare() {
    completed = true
    loading?.cancel()
    editor?.endShare()
  }

  private func finish() {
    guard !completed else { return }
    endShare()
    extensionContext?.completeRequest(returningItems: nil)
  }
}

private struct ShareSheet: View {
  var editor: CaptureEditor?
  var error: CaptureFailure?
  let close: () -> Void
  var protectDismissal: (Bool) -> Void = { _ in }

  private var height: CGFloat {
    switch editor?.session.state {
    case nil: error == nil ? 180 : 376
    case .finished(.saved): 420
    default: 654
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      Capsule().fill(Hub.divider).frame(width: 38, height: 5).padding(.top, 8)
      if let editor {
        CaptureView(editor: editor, close: close)
          .interactiveDismissDisabled(editor.protectShareDraft)
          .onChange(of: editor.protectShareDraft, initial: true) { _, protect in
            protectDismissal(protect)
          }
      } else {
        HStack {
          Brand()
          Spacer()
          RoundButton(title: "Close", icon: "xmark", action: close)
        }.padding(.horizontal, 20).padding(.top, 8)
        if let error {
          HubPage {
            Image(systemName: "xmark.circle").font(.title).foregroundStyle(Hub.error).padding(
              .top, 24)
            Text(
              error == .attachmentTooLarge
                ? "File too large"
                : error == .invalidAttachment ? "Couldn’t read file" : "Can’t share this item"
            ).font(.title.bold()).accessibilityAddTraits(.isHeader).padding(.vertical, 16)
            Text(
              error == .attachmentTooLarge
                ? "The share sheet accepts up to 10 MB. For files up to 40 MB, enable Allow large attachments in Uplink Settings and use the paperclip in the app."
                : error.message
            ).font(.subheadline).foregroundStyle(Hub.muted)
            Spacer(minLength: 24)
            MainAction(title: "Done", action: close)
          }
        } else {
          ProgressView().frame(maxHeight: .infinity)
        }
      }
    }
    .foregroundStyle(Hub.ink)
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, maxHeight: height)
    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30))
    .background {
      UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30)
        .fill(Hub.canvas).ignoresSafeArea(edges: .bottom)
    }
    .frame(maxHeight: .infinity, alignment: .bottom)
    .background(Color.black.opacity(0.18).ignoresSafeArea())
  }
}
