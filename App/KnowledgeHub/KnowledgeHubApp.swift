import SwiftUI

@main
struct KnowledgeHubApp: App {
  private let previewPrivacy = PreviewPrivacy()

  #if DEBUG && targetEnvironment(simulator)
    private let launch = ControlLaunch.parse(Array(CommandLine.arguments.dropFirst()))
  #endif

  var body: some Scene {
    WindowGroup {
      #if DEBUG && targetEnvironment(simulator)
        launch.root { MainCapture() }
      #else
        MainCapture()
      #endif
    }
  }
}

private struct MainCapture: View {
  @Environment(\.scenePhase) private var phase
  @State private var editor = CaptureEditor()
  @State private var showingSources = false
  @State private var showingHistory = false
  @State private var settings: SettingsIntent?

  var body: some View {
    CaptureView(
      editor: editor, settings: { settings = $0 }, history: { showingHistory = true },
      attach: { showingSources = true }
    )
    .modifier(AttachmentPicker(editor: editor, showingSources: $showingSources))
    .sheet(isPresented: $showingHistory) {
      HistoryView(session: editor.session, history: CaptureHistory(), onDiscard: editor.discarded)
    }
    .task(id: phase == .active && settings == nil) {
      guard phase == .active && settings == nil else { return }
      await editor.refresh()
      await withDiscardingTaskGroup { tasks in
        var first = true
        while !Task.isCancelled {
          // A slow transfer must not block the next scheduling scan.
          tasks.addTask { [first, editor] in
            await editor.resumeUploads(onActivation: first)
          }
          first = false
          do { try await Task.sleep(for: .seconds(5)) } catch { return }
        }
      }
    }
    .sheet(item: $settings) { intent in
      SettingsView(setup: RepositorySetup(repository: editor.repository), intent: intent)
    }
  }
}
