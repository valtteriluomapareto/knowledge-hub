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
      let draft = await ShareInput.load(providers, fallback: fallback)
      guard !Task.isCancelled, let self, !completed else { return }
      guard let draft else {
        completed = true
        extensionContext?.cancelRequest(withError: CocoaError(.fileReadCorruptFile))
        return
      }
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
  let close: () -> Void

  private var height: CGFloat {
    switch editor?.session.state {
    case nil: 180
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
        ProgressView().frame(maxHeight: .infinity)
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
