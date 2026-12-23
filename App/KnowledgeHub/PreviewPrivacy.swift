import UIKit

/// Cover the entire scene synchronously, including sheets above the SwiftUI root.
/// Keeping the editor mounted preserves drafts and in-flight work.
@MainActor
final class PreviewPrivacy: NSObject {
  private final class Cover: UIWindow {
    override var canBecomeKey: Bool { false }
  }

  private var covers: [ObjectIdentifier: Cover] = [:]

  init(center: NotificationCenter = .default) {
    super.init()
    for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification] {
      center.addObserver(self, selector: #selector(hideContent), name: name, object: nil)
    }
    for name in [UIScene.didActivateNotification, UIScene.didDisconnectNotification] {
      center.addObserver(self, selector: #selector(restoreContent), name: name, object: nil)
    }
  }

  @objc private func hideContent(_ notification: Notification) {
    guard let scene = notification.object as? UIWindowScene else { return }
    let id = ObjectIdentifier(scene)
    guard covers[id] == nil else { return }
    let cover = Cover(windowScene: scene)
    let controller = UIViewController()
    controller.view.backgroundColor = .systemBackground
    cover.rootViewController = controller
    cover.windowLevel = .alert + 1
    covers[id] = cover
    cover.isHidden = false
  }

  @objc private func restoreContent(_ notification: Notification) {
    guard let scene = notification.object as? UIWindowScene else { return }
    covers.removeValue(forKey: ObjectIdentifier(scene))?.isHidden = true
  }
}
