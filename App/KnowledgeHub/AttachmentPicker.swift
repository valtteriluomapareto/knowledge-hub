import KnowledgeHubCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct AttachmentPicker: ViewModifier {
  static let largeFilesKey = "allowLargeAttachments"
  @AppStorage(AttachmentPicker.largeFilesKey) private var allowLargeLiveFiles = false
  private var allowLarge: Bool {
    editor.service.demo == nil ? allowLargeLiveFiles : allowLargeDemoFiles
  }
  let editor: CaptureEditor
  @Binding var showingSources: Bool
  var allowLargeDemoFiles = false
  @State private var photos = false
  @State private var files = false
  @State private var failure: CaptureFailure?

  func body(content: Content) -> some View {
    content
      .confirmationDialog(
        "Attach photos or files", isPresented: $showingSources, titleVisibility: .visible
      ) {
        Button("Choose from Photos") { photos = true }
        Button("Choose from Files") { files = true }
      }
      .sheet(isPresented: $photos) {
        PhotoPicker { providers in
          photos = false
          guard !providers.isEmpty else { return }
          load { queue in
            let draft = try await ShareInput.capture(
              providers, queue: queue, allowLarge: allowLarge)
            guard draft.attachments.count == providers.count else {
              throw CaptureFailure.invalidAttachment
            }
            return draft.attachments
          }
        }.ignoresSafeArea()
      }
      .fileImporter(
        isPresented: $files, allowedContentTypes: [.data], allowsMultipleSelection: true
      ) { result in
        load { queue in
          let urls = try result.get()
          guard urls.count <= Capture.maximumFiles else { throw CaptureFailure.multipleAttachments }
          var staged: [StagedAttachment] = []
          for url in urls {
            try Task.checkCancellation()
            staged.append(try await Self.stage(url, queue: queue, allowLarge: allowLarge))
          }
          return staged
        }
      }
      .alert(
        "Couldn’t attach file",
        isPresented: Binding(
          get: { failure != nil },
          set: { if !$0 { failure = nil } })
      ) {
        Button("OK") { failure = nil }
      } message: {
        if failure == .attachmentTooLarge {
          Text(
            allowLarge
              ? "Choose a file up to 40 MB."
              : "Choose a file up to 10 MB, or allow files up to 40 MB in Settings.")
        } else {
          Text(failure?.message ?? "")
        }
      }
  }

  private func load(_ read: @escaping @MainActor (CaptureQueue) async throws -> [StagedAttachment])
  {
    guard editor.session.state == .ready else { return }
    let id = editor.beginPicking()
    editor.importTask = Task { @MainActor in
      do {
        guard let queue = editor.service.queue else { throw CaptureFailure.storage }
        let attachments = try await read(queue)
        editor.finishPicking(id, attachments: attachments)
      } catch {
        guard editor.picking == id else { return }
        editor.finishPicking(id, attachments: [])
        if !(error is CancellationError) && (error as? CocoaError)?.code != .userCancelled {
          failure = error as? CaptureFailure ?? .invalidAttachment
        }
      }
    }
  }

  nonisolated static func stage(_ url: URL, queue: CaptureQueue, allowLarge: Bool = false)
    async throws -> StagedAttachment
  {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try queue.stage(url, as: .file, allowLarge: allowLarge)
  }
}

private struct PhotoPicker: UIViewControllerRepresentable {
  let selected: @MainActor ([NSItemProvider]) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(selected: selected) }
  func makeUIViewController(context: Context) -> PHPickerViewController {
    var configuration = PHPickerConfiguration()
    configuration.selectionLimit = Capture.maximumFiles
    configuration.selection = .ordered
    configuration.filter = .images
    configuration.preferredAssetRepresentationMode = .current
    let picker = PHPickerViewController(configuration: configuration)
    picker.delegate = context.coordinator
    return picker
  }
  func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

  @MainActor final class Coordinator: NSObject, PHPickerViewControllerDelegate {
    let selected: @MainActor ([NSItemProvider]) -> Void
    init(selected: @escaping @MainActor ([NSItemProvider]) -> Void) { self.selected = selected }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
      selected(results.map(\.itemProvider))
    }
  }
}
