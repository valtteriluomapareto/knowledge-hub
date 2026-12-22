#if DEBUG && targetEnvironment(simulator)
  import KnowledgeHubCore
  import SwiftUI

  extension ControlLaunch {
    @MainActor @ViewBuilder func root<Normal: View>(normal: () -> Normal) -> some View {
      switch self {
      case .normal: normal()
      case .invalid: Text("Invalid simulator request")
      case .fixture(let fixture, let runID, let shot):
        ControlHost(fixture: fixture, runID: runID, shot: shot)
      }
    }
  }

  /// Consume the permission before drawing. A later scene activation can only report state.
  @MainActor final class InitialExport {
    private var allowed = true
    func invalidate() { allowed = false }
    func once(_ write: () throws -> Void) rethrows {
      guard allowed else { return }
      allowed = false
      try write()
    }
  }

  struct LaunchSnapshot: Encodable {
    let schema = 1
    let run: UUID
    let fixture: String
    let screen: String
    let ready: Bool
    var outcome: String?
    var counts: [String: Int]?
    var pickerCount: Int?
    var hasSelection: Bool?
  }

  extension FixtureRun {
    @MainActor func snapshot(id: UUID) throws -> LaunchSnapshot {
      let screen: String
      switch fixture {
      case .newCapture:
        guard editor.canSave else { throw CaptureFailure.invalidCapture }
        screen = "capture"
      case .saved:
        guard case .finished(.saved) = editor.session.state else { throw CaptureFailure.rejected }
        screen = "receipt"
      case .historyMixed:
        guard history.loaded && !history.failed,
          history.items.map(\.state) == [.queued, .unconfirmed, .saved]
        else { throw CaptureFailure.storage }
        screen = "history"
      case .repositoryPicker:
        guard setup.page == .picker, setup.choices?.repositories.count == 2, setup.selection == nil
        else { throw CaptureFailure.invalidSettings }
        screen = "picker"
      case .attachmentLarge:
        guard editor.canSave, editor.draft.attachment?.info.requiresApp == true else {
          throw CaptureFailure.invalidAttachment
        }
        screen = "attachment"
      case .saveUnconfirmed:
        guard editor.session.state == .finished(.unconfirmed) else {
          throw CaptureFailure.invalidCapture
        }
        screen = "recovery"
      }
      var snapshot = LaunchSnapshot(run: id, fixture: fixture.rawValue, screen: screen, ready: true)
      if fixture == .repositoryPicker {
        snapshot.pickerCount = setup.choices?.repositories.count
        snapshot.hasSelection = setup.selection != nil
      } else {
        let entries =
          fixture == .historyMixed ? history.items : try editor.service.queue?.entries() ?? []
        snapshot.counts = Dictionary(grouping: entries, by: { $0.state.rawValue }).mapValues(
          \.count)
        if case .finished(.saved) = editor.session.state { snapshot.outcome = "saved" }
        if case .finished(.unconfirmed) = editor.session.state { snapshot.outcome = "unconfirmed" }
      }
      return snapshot
    }
  }

  struct ControlHost: View {
    let fixture: Fixture
    let runID: UUID
    let shot: Bool
    @Environment(\.scenePhase) private var phase
    @State private var run: FixtureRun?
    @State private var failed = false
    @State private var closed = false
    @State private var export = InitialExport()
    @State private var presented = false
    @State private var window: UIWindow?

    private var root: URL {
      FileManager.default.temporaryDirectory.appending(path: "HubControl")
    }

    private var state: URL { root.appending(path: runID.uuidString + ".json") }
    private var image: URL { root.appending(path: runID.uuidString + ".png") }

    var body: some View {
      Group {
        if failed {
          Text("Simulator setup failed")
        } else if closed {
          Text("Fixture closed")
        } else if let run {
          screen(run)
            .allowsHitTesting(!shot || presented)
            .background(WindowReader { window = $0 })
            .task(id: phase == .active && window != nil) {
              guard phase == .active, let window else { return }
              await present(run, in: window)
            }
            .onDisappear { invalidate("inactive") }
        } else {
          ProgressView()
        }
      }
      .modifier(ShotStyle(enabled: shot))
      .environment(\.openURL, OpenURLAction { _ in .discarded })
      .onChange(of: phase) { if phase != .active { invalidate("inactive") } }
      .task {
        guard run == nil, !failed else { return }
        do {
          if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
          }
          try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
          invalidate("loading")
          run = try await FixtureRun.seed(fixture, in: root.appending(path: "queue"))
        } catch { fail() }
      }
    }

    @ViewBuilder private func screen(_ run: FixtureRun) -> some View {
      switch fixture {
      case .historyMixed:
        HistoryView(session: run.editor.session, history: run.history)
      case .repositoryPicker:
        SettingsView(setup: run.setup)
      case .newCapture, .saved:
        CaptureView(editor: run.editor, settings: { _ in }, history: {}, attach: {})
      case .attachmentLarge, .saveUnconfirmed:
        CaptureView(editor: run.editor, close: { closed = true })
      }
    }

    private func invalidate(_ reason: String) {
      if reason != "loading" { export.invalidate() }
      let snapshot = LaunchSnapshot(
        run: runID, fixture: fixture.rawValue, screen: failed ? "error" : reason, ready: false)
      do { try JSONEncoder().encode(snapshot).write(to: state, options: .atomic) } catch {
        try? FileManager.default.removeItem(at: state)
      }
      try? FileManager.default.removeItem(at: image)
    }

    private func fail() {
      failed = true
      invalidate("error")
    }

    private func active(_ target: UIWindow) -> Bool {
      !Task.isCancelled && !closed && !failed && window === target && target.isKeyWindow
        && target.windowScene?.activationState == .foregroundActive && !target.isHidden
        && !target.bounds.isEmpty && target.rootViewController?.presentedViewController == nil
    }

    private func present(_ run: FixtureRun, in target: UIWindow) async {
      do {
        // Wait for this SwiftUI hierarchy to be attached and laid out in its own window.
        for _ in 0..<60 {
          try await Task.sleep(for: .milliseconds(32))
          if active(target) { break }
        }
        guard active(target) else {
          invalidate("inactive")
          return
        }
        target.layoutIfNeeded()
        let snapshot = try run.snapshot(id: runID)
        if shot {
          try export.once {
            var drawn = false
            let data = UIGraphicsImageRenderer(bounds: target.bounds).pngData { _ in
              drawn = target.drawHierarchy(in: target.bounds, afterScreenUpdates: true)
            }
            guard drawn && active(target) else { throw CaptureFailure.storage }
            try data.write(to: image, options: .atomic)
          }
        }
        guard active(target) else {
          invalidate("inactive")
          return
        }
        try JSONEncoder().encode(snapshot).write(to: state, options: .atomic)
        presented = true
      } catch is CancellationError {
        return
      } catch { fail() }
    }
  }

  private struct ShotStyle: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
      if enabled {
        content.preferredColorScheme(.light)
          .dynamicTypeSize(.large)
          .environment(\.locale, Locale(identifier: "en_US"))
          .environment(\.timeZone, .gmt)
      } else {
        content
      }
    }
  }

  private struct WindowReader: UIViewRepresentable {
    let onWindow: @MainActor (UIWindow?) -> Void

    final class Probe: UIView {
      var report: (@MainActor (UIWindow?) -> Void)?
      override func didMoveToWindow() {
        super.didMoveToWindow()
        Task { @MainActor in report?(window) }
      }
    }

    func makeUIView(context: Context) -> Probe {
      let probe = Probe()
      probe.report = onWindow
      return probe
    }

    func updateUIView(_ uiView: Probe, context: Context) {}
  }
#endif
