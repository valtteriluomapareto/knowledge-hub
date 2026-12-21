import KnowledgeHubCore
import SwiftUI

struct CaptureView: View {
  @Bindable var editor: CaptureEditor
  var settings: (() -> Void)?
  var history: (() -> Void)?
  var attach: (() -> Void)?
  var close: (() -> Void)?
  @State private var copied = false
  @State private var confirmLeave = false
  @State private var operation: Task<Void, Never>?
  private enum Field { case text, comment }
  @FocusState private var editing: Field?

  private var sharing: Bool { close != nil }
  private var queueOnly: Bool { sharing && editor.draft.attachment?.info.requiresApp == true }
  private var saving: Bool { editor.session.state == .saving }

  var body: some View {
    HubPage {
      if !editor.loaded {
        Spacer()
        ProgressView().frame(maxWidth: .infinity)
        Spacer()
      } else if editor.needsSetup, let settings {
        if editor.hasHistory, let history {
          RoundButton(title: "History", icon: "clock.arrow.circlepath", action: history)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        Spacer(minLength: 40)
        VStack(spacing: 8) {
          BrandMark().scaleEffect(92 / 36).frame(width: 92, height: 92)
          Text("Knowledge Hub").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
        }.frame(maxWidth: .infinity)
        Spacer(minLength: 40)
        MainAction(title: "Connect to GitHub", icon: "link", action: settings)
      } else {
        HStack {
          Brand()
          Spacer()
          if close != nil {
            RoundButton(title: "Close", icon: "xmark", action: leave)
          } else if let settings {
            if let history {
              RoundButton(title: "History", icon: "clock.arrow.circlepath", action: history)
                .disabled(
                  saving)
            }
            RoundButton(title: "Settings", icon: "gearshape", action: settings).disabled(saving)
          }
        }.padding(.vertical, 8)
        if sharing && editor.needsSetup {
          shareSetup
        } else {
          switch editor.session.state {
          case .ready, .saving: compose
          case .finished(.saved): success
          case .finished(.queued): queued
          case .finished(let outcome): recovery(outcome)
          }
        }
      }
    }
    .onChange(of: editor.draft.markdown) { copied = false }
    .onDisappear { cancel() }
    .alert(sharing ? "Close this capture?" : "Start a new capture?", isPresented: $confirmLeave) {
      Button("Cancel", role: .cancel) {}
      Button(sharing ? "Close" : "Start over", role: .destructive) { finish() }
    } message: {
      if saving {
        Text(
          "The save may still finish. If the note was queued, it will resume when you open Knowledge Hub."
        )
      } else if editor.session.note == nil {
        Text("Your unsaved changes will be lost.")
      } else {
        Text(
          "This capture stays on the device. A pending save may already be in GitHub."
        )
      }
    }
  }

  @ViewBuilder private var shareSetup: some View {
    Text("Connect to GitHub first").font(.title.bold()).accessibilityAddTraits(.isHeader)
      .padding(.top, 20)
    Label(
      "Open Knowledge Hub and connect a private repository. Then share this item again.",
      systemImage: "lock"
    ).foregroundStyle(Hub.muted).padding(.vertical, 16)
    if let url = editor.draft.sourceURL {
      Label {
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: url.host() ?? "Link").font(.headline)
          Text(verbatim: url.absoluteString).font(.subheadline).foregroundStyle(Hub.muted)
            .lineLimit(3)
        }
      } icon: {
        Image(systemName: "link").foregroundStyle(Hub.orange)
      }
      .padding(16).frame(maxWidth: .infinity, alignment: .leading)
      .background(Hub.panel, in: RoundedRectangle(cornerRadius: 18))
    }
    Spacer(minLength: 24)
    MainAction(title: "Done", action: leave)
  }

  private func cancel() {
    operation?.cancel()
    editor.session.cancel()
  }

  private func leave() {
    switch editor.session.state {
    case .ready where !editor.edited: finish()
    case .finished(.saved), .finished(.queued): finish()
    default: confirmLeave = true
    }
  }

  private func finish() {
    cancel()
    if let close { close() } else { editor.startOver() }
  }

  @ViewBuilder private var compose: some View {
    HStack {
      Text(
        sharing
          ? (editor.draft.attachment != nil
            ? "Save attachment" : editor.draft.sourceURL == nil ? "Save text" : "Save link")
          : "New capture"
      )
      .font(sharing ? .title.bold() : .largeTitle.bold())
      .accessibilityAddTraits(.isHeader)
      if let attach {
        Spacer()
        if let id = editor.picking {
          ProgressView()
          Button("Cancel") { editor.finishPicking(id, attachment: nil) }
            .frame(minHeight: 44).accessibilityLabel("Cancel attachment import")
        } else {
          RoundButton(title: "Attach a photo or file", icon: "paperclip") {
            editing = nil
            attach()
          }.disabled(saving)
        }
      }
    }.padding(.top, sharing ? 14 : 24)
    VStack(alignment: .leading, spacing: 0) {
      if let file = editor.draft.attachment {
        HStack {
          AttachmentLabel(info: file.info, queueOnly: queueOnly)
          if attach != nil {
            RoundButton(title: "Remove attachment", icon: "xmark", action: editor.removeAttachment)
          }
        }.padding(.bottom, sharing ? 0 : 16)
      }
      if let source = editor.draft.sourceURL {
        sourceField(source)
      } else if !sharing || editor.draft.attachment == nil {
        Text("Link or text").font(.subheadline.weight(.semibold)).foregroundStyle(Hub.muted)
        TextField(
          "Link or text", text: $editor.draft.text,
          prompt: Text("Paste a link or type a note…").foregroundColor(Hub.muted), axis: .vertical
        )
        .focused($editing, equals: .text)
        .font(.title2).lineSpacing(4).lineLimit(sharing ? 2...6 : 4...9)
        .accessibilityLabel("Link or text")
        .padding(.top, 12)
        Divider().padding(.top, 30)
      }
      HStack(spacing: 8) {
        Text("Comment").font(.subheadline.weight(.semibold))
        Text("Optional").font(.footnote)
      }.foregroundStyle(Hub.muted).padding(.top, sharing ? 26 : 16)
      TextField(
        "Comment", text: $editor.draft.comment,
        prompt: Text("Why save this?").foregroundColor(Hub.muted), axis: .vertical
      )
      .focused($editing, equals: .comment)
      .font(.body).lineSpacing(3).lineLimit(2...6)
      .accessibilityLabel("Comment, optional").padding(.top, 12)
    }
    .disabled(saving)
    .padding(.top, sharing ? 22 : 30)

    Spacer(minLength: 24)
    VStack(spacing: 9) {
      if let failure = editor.session.lastError, !saving {
        Text(failure.message).font(.subheadline).foregroundStyle(Hub.warning)
      }
      Divider()
      if let repo = editor.destination {
        if let settings, !saving {
          Button(action: settings) {
            HStack {
              RepositoryLabel(repository: repo)
              Image(systemName: "chevron.right").font(.footnote)
            }.frame(minHeight: 56).contentShape(Rectangle())
          }
        } else {
          RepositoryLabel(repository: repo).frame(minHeight: 56)
        }
        MainAction(
          title: saving ? "Saving…" : queueOnly ? "Queue on iPhone" : "Save to GitHub",
          icon: "square.and.arrow.down",
          busy: saving
        ) {
          editing = nil
          operation = Task { await editor.save() }
        }.disabled(!editor.canSave)
      } else if editor.readError {
        Text(CaptureFailure.keychain.message).font(.subheadline)
        MainAction(title: "Try again", icon: "arrow.clockwise") {
          operation = Task { await editor.refresh() }
        }
      } else if let settings {
        MainAction(title: "Connect to GitHub", icon: "link", action: settings)
      } else if sharing {
        Text(
          "Open Knowledge Hub to connect a private repository, then share again. Closing will discard your changes."
        )
        .font(.subheadline).foregroundStyle(Hub.muted)
        MainAction(title: "Done", action: leave)
      }
      copyButton
    }
  }

  private func sourceField(_ url: URL) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        Image(systemName: "link").font(.title2.bold()).foregroundStyle(Hub.orange)
          .frame(width: 42, height: 42).background(
            Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 13))
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: url.host() ?? "Link").font(.headline)
          TextField("Link or text", text: $editor.draft.text, axis: .vertical)
            .focused($editing, equals: .text)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .font(.subheadline).foregroundStyle(Hub.muted).lineLimit(1...5)
        }
      }
      if editor.draft.text != url.absoluteString {
        Text("Original source included in GitHub note").font(.footnote.bold())
        Text(verbatim: url.absoluteString).font(.footnote).foregroundStyle(Hub.muted)
      }
    }.padding(16).background(Hub.panel, in: RoundedRectangle(cornerRadius: 18))
  }

  @ViewBuilder private var copyButton: some View {
    if editor.offersCopy {
      Button {
        UIPasteboard.general.string = editor.draft.markdown
        copied = true
      } label: {
        Label(copied ? "Copied" : "Copy Markdown", systemImage: copied ? "checkmark" : "doc.on.doc")
          .font(.callout.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48)
      }.disabled(editor.draft.markdown.isEmpty)
    }
  }

  private var queued: some View {
    VStack(spacing: 16) {
      Spacer(minLength: 24)
      Image(systemName: "tray.and.arrow.down").font(.largeTitle).foregroundStyle(Hub.orange)
        .frame(width: 80, height: 80).background(Hub.orange.opacity(0.10), in: Circle())
      Text("Queued on this iPhone").font(.title2.bold()).accessibilityAddTraits(.isHeader)
      Text(
        queueOnly
          ? "Open Knowledge Hub when you’re online to upload the file and save its note."
          : "Open Knowledge Hub when you’re online to finish saving to GitHub."
      )
      .foregroundStyle(Hub.muted)
      if let repo = editor.destination {
        Label("\(repo.displayName) · \(repo.branch)", systemImage: "lock").font(.subheadline)
      }
      Spacer(minLength: 16)
      MainAction(title: sharing ? "Done" : "New capture", action: finish)
      if !queueOnly {
        Button {
          operation = Task { await editor.session.retry() }
        } label: {
          Label("Try again", systemImage: "arrow.clockwise")
        }.frame(minHeight: 44)
      }
    }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
  }

  @ViewBuilder private var success: some View {
    Spacer(minLength: 28)
    VStack(spacing: 14) {
      Image(systemName: "checkmark").font(.title.bold()).foregroundStyle(Hub.success)
        .frame(width: 76, height: 76).background(Hub.success.opacity(0.12), in: Circle())
      Text("Saved to GitHub").font(.title.bold())
      if let repo = editor.destination {
        Text(verbatim: "\(repo.displayName) · \(repo.branch) / inbox")
          .font(.subheadline).foregroundStyle(Hub.muted)
      }
    }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
    Spacer(minLength: 36)
    MainAction(title: sharing ? "Done" : "New capture", action: finish)
  }

  @ViewBuilder private func recovery(_ outcome: SaveOutcome) -> some View {
    let uncertain = outcome == .unconfirmed
    let conflict = outcome == .conflict
    let offline = outcome == .failed(.offline)
    let title =
      uncertain
      ? "Save unconfirmed"
      : conflict ? "File conflict" : offline ? "You’re offline" : "Couldn’t save"
    Label {
      Text(title)
    } icon: {
      Image(systemName: "exclamationmark.circle").foregroundStyle(Hub.warning)
    }
    .font(.title2.bold()).padding(.top, 20).accessibilityAddTraits(.isHeader)
    Group {
      if uncertain {
        Text("We couldn’t confirm the save. Your note may already be in GitHub.")
      } else if conflict {
        Text("A different file already exists at this path. Nothing was overwritten.")
      } else if offline {
        Text("Nothing was sent. Check your connection and try again.")
      } else if let error = editor.session.lastError {
        Text(error.message)
      }
    }.foregroundStyle(Hub.muted).padding(.top, 16)
    VStack(alignment: .leading, spacing: 10) {
      if let file = editor.draft.attachment { AttachmentLabel(info: file.info) }
      if let url = editor.draft.sourceURL {
        Label {
          Text(verbatim: url.host() ?? "Link")
        } icon: {
          Image(systemName: "link").foregroundStyle(Hub.orange)
        }
        .font(.subheadline.bold())
      }
      if let source = editor.draft.sourceURL, editor.draft.text == source.absoluteString {
        Text(verbatim: editor.draft.comment.isEmpty ? source.absoluteString : editor.draft.comment)
          .lineLimit(5).textSelection(.enabled)
      } else {
        Text(verbatim: editor.draft.markdown).lineLimit(6).textSelection(.enabled)
      }
      if let source = editor.draft.sourceURL, editor.draft.text != source.absoluteString {
        Text("Copy Markdown includes your edits and comment. Copy the original source separately.")
          .font(.footnote).foregroundStyle(Hub.muted)
        Text(verbatim: source.absoluteString).font(.footnote).textSelection(.enabled)
      }
    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
      .background(Hub.panel, in: RoundedRectangle(cornerRadius: 18)).padding(.vertical, 18)
    if let repo = editor.destination {
      Text(verbatim: "\(repo.displayName) · \(repo.branch)").font(.subheadline.bold())
    }
    if let note = editor.session.note, let attachment = note.attachment?.info {
      Text(verbatim: "inbox/assets/\(note.id.uuidString.lowercased()).\(attachment.kind.rawValue)")
        .font(.footnote.monospaced()).textSelection(.enabled)
    }
    if (uncertain || conflict), let note = editor.session.note {
      Text(verbatim: note.path).font(.footnote.monospaced()).textSelection(.enabled).padding(
        .top, 5)
    }
    Text(
      uncertain
        ? "Your capture stays on this device. Retry checks the same file first."
        : "Your capture stays on this device. Check the original destination before trying again."
    )
    .font(.subheadline).foregroundStyle(Hub.muted).padding(.top, 8)
    if uncertain, let error = editor.session.lastError {
      Text(error.message).font(.subheadline).foregroundStyle(Hub.warning).padding(.top, 8)
    }
    Spacer(minLength: 20)
    if !sharing {
      Button("New capture", action: leave).frame(maxWidth: .infinity, minHeight: 48)
    }
    if !conflict {
      MainAction(title: uncertain ? "Check and retry" : "Try again", icon: "arrow.clockwise") {
        operation = Task { await editor.session.retry() }
      }
    }
    copyButton.padding(.top, 9)
  }
}

struct AttachmentLabel: View {
  let info: AttachmentInfo
  var queueOnly = false

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: info.kind == .pdf ? "doc.richtext" : "photo")
        .font(.title2).foregroundStyle(Hub.orange)
        .frame(width: 44, height: 44).background(Color(uiColor: .systemBackground), in: Circle())
      VStack(alignment: .leading, spacing: 6) {
        Text(
          verbatim: info.label + " · "
            + ByteCountFormatter.string(fromByteCount: Int64(info.size), countStyle: .file)
        )
        .font(.headline)
        Text(
          queueOnly
            ? "Open Knowledge Hub after queueing to upload the file."
            : "The note will link to the original file."
        )
        .font(.subheadline).foregroundStyle(Hub.muted)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
      .background(Hub.panel, in: RoundedRectangle(cornerRadius: 18))
  }
}
