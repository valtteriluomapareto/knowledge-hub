import SwiftUI
import Testing
import UIKit
@testable import KnowledgeHub
@testable import KnowledgeHubCore

private let repo = Repository(id: 1, fullName: "example/notes", branch: "main")

private actor HostedAccount: AccountStore {
  func read() -> GitHubAccount? { GitHubAccount(repository: repo, token: "fixture") }
  func store(_ account: GitHubAccount, ifCurrent: @Sendable () throws -> Void) {}
  func remove() {}
}

@MainActor
struct HostedAnnouncementTests {
  enum Host: CaseIterable { case shareSheet, activeApp, inactiveApp }

  /// The extension hosts the editor in UIKit, where SwiftUI never reports an active scene.
  @Test(.timeLimit(.minutes(1)), arguments: Host.allCases)
  func onlyTheAppWaitsForAnActiveScene(host: Host) async throws {
    let sharing = host == .shareSheet
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let service = InboxService(
      keychain: HostedAccount(),
      client: GitHubClient { _ in throw URLError(.notConnectedToInternet) },
      queue: CaptureQueue(directory: directory), fromExtension: sharing)
    let editor = CaptureEditor(draft: Capture(text: "Example"), service: service)
    await editor.refresh()

    let (updates, rendered) = AsyncStream<ScenePhase>.makeStream()
    let observed = Observed(editor: editor, sharing: sharing) { rendered.yield($0) }
    let content =
      switch host {
      case .shareSheet: AnyView(observed)
      case .activeApp: AnyView(observed.environment(\.scenePhase, .active))
      case .inactiveApp: AnyView(observed.environment(\.scenePhase, .inactive))
      }
    let scene = try #require(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = UIHostingController(rootView: content)
    window.makeKeyAndVisible()
    defer { window.isHidden = true }

    await editor.save()
    let announcement = try #require(editor.session.announcement)
    var phases = updates.makeAsyncIterator()
    let phase = await phases.next()
    if sharing { #expect(phase == .background) }
    // Taking the result again shows whether the view already delivered it.
    let undelivered = announcement.take(ifVisible: true)
    #expect(undelivered == (host == .inactiveApp ? "Queued on this iPhone" : nil))
  }
}

private struct Observed: View {
  let editor: CaptureEditor
  let sharing: Bool
  let rendered: (ScenePhase) -> Void
  @Environment(\.scenePhase) private var phase

  var body: some View {
    CaptureView(editor: editor, close: sharing ? {} : nil)
      .onChange(of: editor.session.announcement, initial: true) { _, new in
        // Report after every change handler in this update has run.
        if new != nil { Task { rendered(phase) } }
      }
  }
}
