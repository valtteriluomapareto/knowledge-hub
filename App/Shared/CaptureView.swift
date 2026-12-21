import KnowledgeHubCore
import SwiftUI

struct CaptureView: View {
  @State private var draft: Capture
  @State private var copied = false
  private let close: (() -> Void)?

  init(text: String = "", close: (() -> Void)? = nil) {
    _draft = State(initialValue: Capture(text: text))
    self.close = close
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("New note") {
          TextField("Link or text", text: $draft.text, axis: .vertical)
            .lineLimit(3...8)
          TextField("Add a comment", text: $draft.comment, axis: .vertical)
            .lineLimit(1...4)
        }
        Section {
          Button {
            UIPasteboard.general.string = draft.markdown
            copied = true
          } label: {
            Label(
              copied ? "Copied" : "Copy Markdown",
              systemImage: copied ? "checkmark" : "doc.on.doc")
          }
          .disabled(draft.markdown.isEmpty)
        } footer: {
          Text("Drafts aren’t saved. Copy the note before closing.")
        }
      }
      .navigationTitle("Knowledge Hub")
      .onChange(of: draft.markdown) { copied = false }
      .toolbar {
        if let close {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close", action: close)
          }
        }
      }
    }
  }
}
