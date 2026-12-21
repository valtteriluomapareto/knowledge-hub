import SwiftUI

@main
struct KnowledgeHubApp: App {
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
  @State private var showingSettings = false

  var body: some View {
    CaptureView(
      editor: editor, settings: { showingSettings = true }, history: { showingHistory = true },
      attach: { showingSources = true }
    )
    .modifier(AttachmentPicker(editor: editor, showingSources: $showingSources))
    .sheet(isPresented: $showingHistory) {
      HistoryView(session: editor.session, history: CaptureHistory())
    }
    .task(id: phase == .active && !showingSettings) {
      guard phase == .active && !showingSettings else { return }
      await editor.refresh()
      var first = true
      while !Task.isCancelled {
        await InboxService.shared.resume(onActivation: first, keeping: editor.draft.attachment)
        first = false
        if let id = editor.session.note?.id,
          let item = try? await InboxService.shared.entries().first(where: { $0.id == id })
        {
          editor.session.reconcile(item)
        }
        do { try await Task.sleep(for: .seconds(5)) } catch { return }
      }
    }
    .fullScreenCover(isPresented: $showingSettings) {
      SettingsView(setup: RepositorySetup(repository: editor.repository))
    }
  }
}
