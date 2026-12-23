import KnowledgeHubCore
import SwiftUI

struct DemoEntry: View {
  let setup: RepositorySetup
  let enter: (InboxService) -> Void
  @State private var confirm = false
  @State private var failed = false

  var body: some View {
    Button("Try demo", systemImage: "iphone") { confirm = true }
      .fontWeight(.semibold).frame(minHeight: 44)
      .alert("Try Uplink without GitHub?", isPresented: $confirm) {
        Button("Cancel", role: .cancel) {}
        Button("Start demo") {
          Task {
            do { enter(try await setup.startDemo()) } catch { failed = true }
          }
        }
      } message: {
        Text(
          "Captures from Uplink and the share sheet stay on this iPhone. Ending the demo deletes them. Any token in this form will be cleared."
        )
      }
      .alert("Couldn’t start demo", isPresented: $failed) {
        Button("OK", role: .cancel) {}
      } message: {
        Text("Make sure this iPhone is unlocked and no repository is connected.")
      }
  }
}

struct DemoSettings: View {
  let demo: DemoInbox
  @Binding var allowLarge: Bool
  let onEnd: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var offline = false
  @State private var confirm = false
  @State private var failed = false

  var body: some View {
    VStack(spacing: 0) {
      SheetHeader(title: "Demo settings") { dismiss() }
      HubPage {
        Text("Demo inbox").font(.largeTitle.bold()).padding(.top, 24)
          .accessibilityAddTraits(.isHeader)
        Text(
          "Captures from Uplink and the share sheet stay on this iPhone. Open History to see the Markdown for each saved note."
        )
        .foregroundStyle(Hub.muted).padding(.vertical, 16)
        VStack(alignment: .leading, spacing: 12) {
          Toggle(
            "Simulate offline",
            isOn: Binding(
              get: { offline },
              set: { value in
                do {
                  try demo.setOffline(value)
                  offline = value
                } catch { failed = true }
              }))
          Text(
            "New captures wait in the queue. Turn this off and close Settings to finish saving them."
          )
          .font(.subheadline).foregroundStyle(Hub.muted)
          HubRule()
          Toggle("Allow large attachments", isOn: $allowLarge)
          Text(
            "Try files up to 40 MB in the app until you close it. The share sheet accepts up to 10 MB."
          )
          .font(.subheadline).foregroundStyle(Hub.muted)
        }.hubPanel()
        Button("End demo", role: .destructive) { confirm = true }
          .font(.headline).foregroundStyle(Hub.error).frame(maxWidth: .infinity, minHeight: 56)
          .padding(.top, 16)
        HelpLinks()
      }
    }
    .background(Hub.canvas.ignoresSafeArea())
    .task { do { offline = try demo.isOffline() } catch { failed = true } }
    .alert("End demo and delete its data?", isPresented: $confirm) {
      Button("Cancel", role: .cancel) {}
      Button("Delete and end demo", role: .destructive) {
        do {
          try demo.end()
          onEnd()
        } catch { failed = true }
      }
    } message: {
      Text(
        "All demo notes, queued captures, drafts and attachments will be deleted from this iPhone. This can’t be undone."
      )
    }
    .alert("Couldn’t update demo inbox", isPresented: $failed) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Unlock this iPhone and try again.")
    }
  }
}
