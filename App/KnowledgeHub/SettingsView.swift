import KnowledgeHubCore
import SwiftUI

struct SettingsView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var setup: RepositorySetup
  @State private var lookup: Task<Void, Never>?
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage(AttachmentPicker.largeFilesKey) private var allowLarge = false
  @State private var confirmDisconnect = false
  @State private var instructions = false

  init(setup: RepositorySetup) {
    _setup = State(initialValue: setup)
  }

  private var root: Bool {
    setup.page == .connected || (setup.page == .token && setup.repository == nil)
  }

  var body: some View {
    HubPage {
      HStack {
        RoundButton(title: root ? "Close" : "Back", icon: root ? "xmark" : "chevron.left") {
          lookup?.cancel()
          if root { dismiss() } else { setup.back() }
        }
        Spacer()
        Text("Settings").font(.headline)
        Spacer()
        Color.clear.frame(width: 44, height: 44)
      }.padding(.vertical, 8)
      switch setup.page {
      case .connected:
        if let repo = setup.repository { connected(repo) }
      case .token: tokenEntry
      case .loading:
        heading("Finding repositories")
        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
      case .picker:
        if let choices = setup.choices, !choices.repositories.isEmpty {
          picker(choices.repositories)
        } else {
          retry(
            "No repositories found",
            "This token can’t see any private repositories. Check its repository access on GitHub, then try again."
          )
        }
      case .failed:
        let failure = setup.error ?? .unavailable
        retry(failure == .offline ? "Can’t reach GitHub" : "Can’t connect", failure.message)
      }
    }
    .onChange(of: scenePhase) { if scenePhase != .active { setup.revealed = false } }
    .disabled(setup.committing)
    .interactiveDismissDisabled(setup.committing)
    .onDisappear { lookup?.cancel() }
    .alert("Disconnect repository?", isPresented: $confirmDisconnect) {
      Button("Cancel", role: .cancel) {}
      Button("Disconnect", role: .destructive) { Task { await setup.disconnect() } }
    } message: {
      Text("This removes the token from this iPhone. Notes in GitHub will stay there.")
    }
  }

  private func heading(_ title: String) -> some View {
    Text(title).font(.largeTitle.bold()).padding(.top, 24).accessibilityAddTraits(.isHeader)
  }

  private func caption(_ text: String) -> some View {
    Text(text).font(.subheadline).foregroundStyle(Hub.muted)
      .fixedSize(horizontal: false, vertical: true).padding(.top, 12)
  }

  private func discover(saved: Bool = false) {
    guard setup.page != .loading else { return }
    lookup?.cancel()
    lookup = Task { await setup.discover(useSaved: saved) }
  }

  @ViewBuilder private var tokenEntry: some View {
    heading(setup.repository == nil ? "Connect GitHub" : "Update token")
    caption("Paste a fine-grained personal access token to find your private repositories.")
    Text("Personal access token").font(.subheadline.weight(.semibold)).padding(.top, 20)
    HStack {
      Group {
        if setup.revealed {
          TextField("Personal access token", text: $setup.token)
        } else {
          SecureField("Personal access token", text: $setup.token)
        }
      }
      .privacySensitive()
      .textInputAutocapitalization(.never).autocorrectionDisabled()
      .keyboardType(.asciiCapable).submitLabel(.continue)
      .onSubmit { if validInput { discover() } }
      Button {
        setup.revealed.toggle()
      } label: {
        Image(systemName: setup.revealed ? "eye.slash" : "eye")
          .foregroundStyle(Hub.muted).frame(width: 44, height: 44)
      }.accessibilityLabel(setup.revealed ? "Hide token" : "Show token")
    }
    .padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 54)
    .background(Hub.panel, in: RoundedRectangle(cornerRadius: 15)).padding(.top, 8)
    caption("Give the token read and write access to Contents for the repository you want to use.")
    DisclosureGroup("How to create a token", isExpanded: $instructions) {
      VStack(alignment: .leading, spacing: 10) {
        Text(
          "Choose the repository owner and select only your private notes repository. Under Repository permissions, set Contents to Read and write. Generate the token and paste it here."
        )
        if let url = URL(string: "https://github.com/settings/personal-access-tokens/new") {
          Link("Create token on GitHub ↗", destination: url).fontWeight(.semibold)
        }
      }.font(.subheadline).padding(.vertical, 10)
    }.font(.callout.weight(.medium)).padding(.vertical, 14)
    Spacer(minLength: 32)
    HStack(spacing: 10) {
      Image(systemName: "lock")
      Text("Your token is saved in Keychain only after you connect a repository.")
    }.font(.footnote).foregroundStyle(Hub.muted).padding(.horizontal, 12).padding(.bottom, 22)
    MainAction(title: "Continue") { discover() }.disabled(!validInput)
  }

  private var validInput: Bool {
    !setup.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var differentToken: some View {
    Button {
      setup.token = ""
      lookup?.cancel()
      setup.editToken()
    } label: {
      HStack(spacing: 7) {
        Text("Use a different token")
        Image(systemName: "chevron.right").font(.footnote)
      }.font(.callout.weight(.medium)).frame(minHeight: 44)
    }.padding(.top, 8)
  }

  @ViewBuilder private func picker(_ repositories: [Repository]) -> some View {
    heading("Choose repository")
    caption(
      repositories.count == 1
        ? "Your token can access one private repository. Confirm where to save your notes."
        : "Select a private repository. Notes go in the inbox/ folder on its default branch.")
    Divider().padding(.top, 24)
    LazyVStack(spacing: 0) {
      ForEach(repositories, id: \.id) { repo in
        let selected = setup.selection == repo
        Button {
          setup.selection = repo
        } label: {
          HStack {
            RepositoryLabel(repository: repo, picker: true)
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
              .font(.title2).foregroundStyle(selected ? Hub.orange : Color(uiColor: .tertiaryLabel))
              .accessibilityHidden(true)
          }.padding(.vertical, 10).frame(minHeight: 77).contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
        Divider()
      }
    }
    differentToken
    Spacer(minLength: 24)
    MainAction(
      title: setup.committing ? "Connecting…" : "Connect", icon: "lock", busy: setup.committing
    ) {
      Task { await setup.connect() }
    }.disabled(setup.selection == nil)
  }

  @ViewBuilder private func retry(_ title: String, _ detail: String) -> some View {
    heading(title)
    caption(detail)
    differentToken
    Spacer(minLength: 24)
    MainAction(title: "Try again", icon: "arrow.clockwise") { discover() }
  }

  private func row(_ title: String, _ icon: String, value: String? = nil) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon).foregroundStyle(Hub.muted).frame(width: 20)
      if let value {
        ViewThatFits(in: .horizontal) {
          HStack {
            Text(title).fixedSize()
            Spacer(minLength: 8)
            Text(verbatim: value).foregroundStyle(Hub.muted).fixedSize()
          }
          VStack(alignment: .leading, spacing: 6) {
            Text(title).fontWeight(.medium)
            Text(verbatim: value).foregroundStyle(Hub.muted)
              .fixedSize(horizontal: false, vertical: true)
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        Text(title).fontWeight(.semibold)
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Hub.muted)
      }
    }.font(.callout).padding(.vertical, 8).frame(minHeight: value == nil ? 54 : 62)
      .contentShape(Rectangle())
  }

  @ViewBuilder private func connected(_ repo: Repository) -> some View {
    heading("GitHub")
    Label("Private repository connected", systemImage: "checkmark")
      .foregroundStyle(Hub.success).font(.callout.weight(.medium)).padding(.top, 12)
    Divider().padding(.top, setup.verified != nil || setup.error != nil ? 16 : 32)
    row("Repository", "lock", value: repo.displayName)
    Divider()
    row("Branch", "arrow.triangle.branch", value: repo.branch)
    Divider()
    row("Folder", "folder", value: "inbox/")
    Divider().padding(.bottom, 13)
    Button {
      lookup = Task { await setup.checkConnection() }
    } label: {
      row(setup.checking ? "Checking…" : "Check connection", "checkmark.shield")
    }
    .disabled(setup.checking)
    if let verified = setup.verified, setup.error == nil {
      VStack(alignment: .leading, spacing: 5) {
        Label("Private repository verified", systemImage: "checkmark.circle")
          .font(.callout.weight(.semibold)).foregroundStyle(Hub.success)
        Text(verbatim: "ID \(verified.id) · \(verified.fullName) · \(verified.branch)")
        Text("Write access is unverified until you save a note.").foregroundStyle(Hub.muted)
      }.font(.footnote).padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Hub.success.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    } else if let error = setup.error {
      VStack(alignment: .leading, spacing: 5) {
        Label(
          error == .offline ? "Can’t reach GitHub" : "Connection issue",
          systemImage: "exclamationmark.circle"
        )
        .font(.callout.weight(.semibold)).foregroundStyle(Hub.warning)
        Text(error.message).font(.subheadline)
      }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Hub.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }
    Button {
      lookup?.cancel()
      discover(saved: true)
    } label: {
      row("Change repository", "folder")
    }
    Button {
      lookup?.cancel()
      setup.editToken()
    } label: {
      row("Update token", "key")
    }
    caption(
      "The app and share extension use the same token. Disconnecting removes it from this iPhone and leaves your notes in GitHub."
    )
    Button("Disconnect repository") {
      lookup?.cancel()
      confirmDisconnect = true
    }
    .font(.headline).foregroundStyle(Hub.warning).frame(minHeight: 48).padding(.top, 16)
    Divider().padding(.vertical, 12)
    Toggle("Allow large attachments", isOn: $allowLarge)
      .font(.callout.weight(.medium)).tint(Hub.orange)
    caption(
      "Raise the in-app limit from 10 MB to 40 MB. Large files use more data and grow your repository. Keep the app open during upload. Sharing from other apps stays limited to 10 MB."
    )
    Spacer(minLength: 24)
    MainAction(title: "Done", busy: setup.committing) { dismiss() }
  }
}
