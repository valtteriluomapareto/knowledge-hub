import SwiftUI

@main
struct KnowledgeHubApp: App {
  @State private var editor = CaptureEditor()
  @State private var showingSettings = false

  var body: some Scene {
    WindowGroup {
      CaptureView(editor: editor, settings: { showingSettings = true })
        .task(id: showingSettings) {
          if !showingSettings { await editor.refresh() }
        }
        .fullScreenCover(isPresented: $showingSettings) {
          SettingsView(repository: editor.repository)
        }
    }
  }
}
