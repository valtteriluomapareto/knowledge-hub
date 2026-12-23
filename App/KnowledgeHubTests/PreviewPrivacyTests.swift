import Testing
import UIKit
@testable import KnowledgeHub

@MainActor
struct PreviewPrivacyTests {
  @Test func inactiveSceneCoversPresentedContentWithoutReplacingIt() throws {
    let scene = try #require(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let center = NotificationCenter()
    let privacy = PreviewPrivacy(center: center)
    defer { withExtendedLifetime(privacy) {} }
    let window = UIWindow(windowScene: scene)
    let root = UIViewController()
    window.rootViewController = root
    window.isHidden = false
    defer { window.isHidden = true }
    let sheet = UIViewController()
    root.present(sheet, animated: false)
    let original = scene.windows
    center.post(name: UIScene.willDeactivateNotification, object: scene)
    center.post(name: UIScene.didEnterBackgroundNotification, object: scene)
    let covers = scene.windows.filter { !original.contains($0) && !$0.isHidden }
    #expect(covers.count == 1)
    let cover = try #require(covers.first)
    #expect(cover.windowLevel > window.windowLevel)
    #expect(!cover.isKeyWindow)
    #expect(cover.bounds == window.bounds)
    #expect(cover.rootViewController?.view.backgroundColor?.cgColor.alpha == 1)
    center.post(name: UIScene.didActivateNotification, object: scene)
    #expect(cover.isHidden)
    #expect(root.presentedViewController === sheet)
    center.post(name: UIScene.willDeactivateNotification, object: scene)
    center.post(name: UIScene.didDisconnectNotification, object: scene)
    #expect(scene.windows.filter { !original.contains($0) && !$0.isHidden }.isEmpty)
  }
}
