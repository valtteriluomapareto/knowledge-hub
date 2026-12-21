import SwiftUI
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    let providers = items.flatMap { $0.attachments ?? [] }
    for type in [UTType.url, .plainText] {
      guard
        let provider = providers.first(where: {
          $0.hasItemConformingToTypeIdentifier(type.identifier)
        })
      else { continue }

      provider.loadItem(forTypeIdentifier: type.identifier) { [weak self] value, _ in
        let text = (value as? URL)?.absoluteString ?? (value as? String)
        Task { @MainActor in
          self?.showDraft(text)
        }
      }
      return
    }
    showDraft(items.first?.attributedContentText?.string)
  }

  private func showDraft(_ text: String?) {
    guard let text, !text.isEmpty else {
      extensionContext?.cancelRequest(withError: CocoaError(.fileReadCorruptFile))
      return
    }
    let host = UIHostingController(
      rootView: CaptureView(text: text) { [weak self] in
        self?.extensionContext?.completeRequest(returningItems: nil)
      })
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)
  }
}
