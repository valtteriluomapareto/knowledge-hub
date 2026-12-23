import KnowledgeHubCore
import SwiftUI

final class ShareViewController: UIViewController {
  private var loading: Task<Void, Never>?
  private var completed = false
  private var editor: CaptureEditor?
  private var service: InboxService?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
    let sheet = ShareSheet(close: { [weak self] in self?.finish() })
    let host = UIHostingController(rootView: sheet)
    host.view.backgroundColor = .clear
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)

    load(host)
  }

  private func load(_ host: UIHostingController<ShareSheet>) {
    guard !completed else { return }
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    let providers = items.flatMap { $0.attachments ?? [] }
    let close = host.rootView.close
    host.rootView = ShareSheet(close: close)
    loading?.cancel()
    loading = Task { [weak self, weak host] in
      let draft: Capture
      let service: InboxService
      do {
        service = try self?.service ?? InboxService.current()
        self?.service = service
        draft = try await ShareInput.sharedCapture(
          providers, fallback: items.lazy.compactMap { $0.attributedContentText?.string }.first,
          service: service)
      } catch {
        guard !Task.isCancelled, self?.completed == false else { return }
        host?.rootView = ShareSheet(
          demo: self?.service?.demo != nil, error: error as? CaptureFailure ?? .invalidAttachment,
          close: close,
          retry: { [weak self, weak host] in
            if let host { self?.load(host) }
          })
        return
      }
      guard !Task.isCancelled, let self, !completed else { return }
      let editor = CaptureEditor(draft: draft, service: service)
      self.editor = editor
      await editor.refresh()
      guard !Task.isCancelled, !completed else { return }
      host?.rootView = ShareSheet(
        editor: editor, close: close,
        protectDismissal: { [weak self] protect in
          self?.isModalInPresentation = protect
        })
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
  @AccessibilityFocusState private var focusError: Bool
  var editor: CaptureEditor?
  var demo = false
  var error: CaptureFailure?
  let close: () -> Void
  var retry: (() -> Void)?
  var protectDismissal: (Bool) -> Void = { _ in }

  private func errorTitle(_ error: CaptureFailure) -> String {
    switch error {
    case .unconfigured: "Connect to GitHub first"
    case .keychain: "Unlock your iPhone"
    case .invalidAttachment: "Couldn’t read file"
    case .attachmentTooLarge: "File too large"
    default: "Can’t share this item"
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      if let editor {
        CaptureView(editor: editor, close: close)
          .interactiveDismissDisabled(editor.protectShareDraft)
          .onChange(of: editor.protectShareDraft, initial: true) { _, protect in
            protectDismissal(protect)
          }
      } else {
        SheetHeader(title: demo ? "Demo · On this iPhone" : nil, action: close)
        if let error {
          HubPage {
            Image(systemName: "xmark.circle").font(.title).foregroundStyle(Hub.error).padding(
              .top, 24)
            Text(errorTitle(error)).font(.title.bold()).accessibilityAddTraits(.isHeader).padding(
              .vertical, 16)
            Text(
              error == .attachmentTooLarge
                ? demo
                  ? "Choose a file up to 10 MB in the share sheet."
                  : "The share sheet accepts up to 10 MB. For files up to 40 MB, enable Allow large attachments in Uplink Settings and use the paperclip in the app."
                : error == .unconfigured
                  ? "Open Uplink and connect a private repository. Then share this item again."
                  : error.message
            ).font(.subheadline).foregroundStyle(Hub.muted)
              .accessibilityFocused($focusError)
              .onAppear { focusError = true }
            Spacer(minLength: 24)
            if error == .keychain, let retry {
              MainAction(title: "Try again", icon: "arrow.clockwise", action: retry)
            } else {
              MainAction(title: "Done", action: close)
            }
          }
        } else {
          ProgressView().accessibilityLabel("Loading shared item").frame(maxHeight: .infinity)
        }
      }
    }
    .foregroundStyle(Hub.ink)
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Hub.canvas.ignoresSafeArea())
  }
}
