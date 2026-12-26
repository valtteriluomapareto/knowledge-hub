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

  private let enterDemo: ((InboxService) -> Void)?
  private let intent: SettingsIntent

  init(
    setup: RepositorySetup, intent: SettingsIntent = .open,
    enterDemo: ((InboxService) -> Void)? = nil
  ) {
    self.enterDemo = enterDemo
    self.intent = intent
    _setup = State(initialValue: setup)
  }

  private var root: Bool {
    setup.page == .connected || (setup.page == .token && setup.repository == nil)
  }

  var body: some View {
    VStack(spacing: 0) {
      SheetHeader(title: "Settings", back: !root) {
        lookup?.cancel()
        if root { dismiss() } else { setup.back() }
      }
      HubPage {
        switch setup.page {
        case .connected:
          if let repo = setup.repository { connected(repo) }
        case .token: tokenEntry
        case .loading:
          Spacer()
          VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text("Finding repositories").font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text("Checking access on GitHub…").foregroundStyle(Hub.muted)
          }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
          Spacer()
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
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if setup.page == .connected {
        MainAction(title: "Done", busy: setup.committing) { dismiss() }
          .padding(.horizontal, 20).padding(.vertical, 12).background(Hub.canvas)
      }
    }
    .background(Hub.canvas.ignoresSafeArea())
    .onChange(of: scenePhase) { if scenePhase != .active { setup.revealed = false } }
    .disabled(setup.committing)
    .interactiveDismissDisabled(setup.committing)
    .announceResult(setup.announcement, active: scenePhase == .active && !confirmDisconnect)
    .task { await setup.open(intent) }
    .onDisappear {
      lookup?.cancel()
      setup.dismiss()
    }
    .alert("Disconnect repository?", isPresented: $confirmDisconnect) {
      Button("Stay connected", role: .cancel) {}
      Button("Disconnect from iPhone", role: .destructive) { Task { await setup.disconnect() } }
    } message: {
      let pending = setup.pending.summary.map { $0 + "\n\n" } ?? ""
      Text(
        verbatim: pending
          + "Disconnecting removes the token from this iPhone without revoking it on GitHub. Pending notes and files stay here. Reconnecting the original repository resumes eligible uploads automatically. An upload in progress may still finish."
      )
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
    caption("Use an expiring fine-grained token limited to a dedicated private notes repository.")
    Text("Personal access token").font(.subheadline.weight(.semibold)).padding(.top, 20)
    HStack {
      Group {
        if setup.revealed {
          TextField(
            "Personal access token", text: $setup.token,
            prompt: Text("Paste token").foregroundColor(Hub.muted))
        } else {
          SecureField(
            "Personal access token", text: $setup.token,
            prompt: Text("Paste token").foregroundColor(Hub.muted))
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
    .padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 56)
    .background(Hub.panel, in: RoundedRectangle(cornerRadius: 16)).padding(.top, 8)
    caption(
      "Contents read and write access applies to the whole repository, including files outside inbox/."
    )
    HubRule().padding(.top, 16)
    DisclosureGroup(
      enterDemo == nil ? "How to create a token" : "Setup help", isExpanded: $instructions
    ) {
      VStack(alignment: .leading, spacing: 10) {
        Text(
          "Choose the repository owner and select only your private notes repository. Under Repository permissions, set Contents to Read and write. Generate the token and paste it here."
        )
        if let url = URL(string: "https://github.com/settings/personal-access-tokens/new") {
          Link("Create token on GitHub ↗", destination: url).fontWeight(.semibold)
        }
        if let enterDemo, setup.repository == nil {
          DemoEntry(setup: setup, enter: enterDemo)
        }
      }.font(.subheadline).padding(.vertical, 10)
    }.font(.headline).padding(.vertical, 20)
    HubRule()
    Spacer(minLength: 32)
    HStack(spacing: 10) {
      Image(systemName: "lock")
      Text("Your token is stored in Keychain on this iPhone only after you connect a repository.")
    }.font(.footnote).foregroundStyle(Hub.muted).padding(.bottom, 20)
    MainAction(title: "Continue") { discover() }.disabled(!validInput)
    HelpLinks()
  }

  private var validInput: Bool {
    !setup.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var differentToken: some View {
    Button {
      lookup?.cancel()
      setup.editToken()
    } label: {
      Text("Use a different token").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
    }
  }

  @ViewBuilder private var pendingNotice: some View {
    if let summary = setup.pending.summary {
      VStack(alignment: .leading, spacing: 8) {
        Text(verbatim: summary).font(.subheadline.weight(.semibold))
        Text(
          "Switching to a different repository affects future captures only. Pending captures stay with their original repository."
        )
        .font(.subheadline).foregroundStyle(Hub.muted)
      }.hubPanel()
    }
  }

  @ViewBuilder private func picker(_ repositories: [Repository]) -> some View {
    heading("Choose repository")
    caption(
      repositories.count == 1
        ? "Your token can access one private repository. Confirm where to save your notes."
        : "Select a private repository. Notes go in the inbox/ folder on its default branch.")
    pendingNotice.padding(.top, 16)
    HubRule().padding(.top, 16)
    LazyVStack(spacing: 0) {
      ForEach(repositories, id: \.id) { repo in
        let selected = setup.selection == repo
        Button {
          setup.selection = repo
        } label: {
          HStack {
            RepositoryLabel(repository: repo)
            Image(systemName: selected ? "checkmark.circle" : "circle")
              .font(.title2).foregroundStyle(selected ? Hub.success : Hub.muted)
              .accessibilityHidden(true)
          }.padding(.vertical, 10).frame(minHeight: 78).contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
        HubRule()
      }
    }
    differentToken
    Spacer(minLength: 24)
    MainAction(
      title: setup.committing ? "Connecting…" : "Connect", busy: setup.committing
    ) {
      Task { await setup.connect() }
    }.disabled(setup.selection == nil)
  }

  @ViewBuilder private func retry(_ title: String, _ detail: String) -> some View {
    heading(title)
    caption(detail)
    if !setup.needsToken { differentToken }
    Spacer(minLength: 24)
    if setup.needsToken {
      MainAction(title: "Enter token again") { setup.editToken() }
    } else {
      MainAction(title: "Try again", icon: "arrow.clockwise") { discover() }
    }
  }

  private func row(_ title: String, _ icon: String, value: String? = nil) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon).foregroundStyle(Hub.muted).fixedSize().frame(minWidth: 20)
        .accessibilityHidden(true)
      if let value {
        ViewThatFits(in: .horizontal) {
          HStack {
            Text(title).fixedSize()
            Spacer(minLength: 8)
            Text(verbatim: value).font(.subheadline).foregroundStyle(Hub.muted).fixedSize()
          }
          VStack(alignment: .leading, spacing: 6) {
            Text(title).fontWeight(.medium)
            Text(verbatim: value).font(.subheadline).foregroundStyle(Hub.muted)
              .fixedSize(horizontal: false, vertical: true)
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        Text(title).fontWeight(.semibold)
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Hub.muted)
      }
    }.padding(.vertical, 8).frame(minHeight: 50)
      .contentShape(Rectangle())
  }

  @ViewBuilder private func connected(_ repo: Repository) -> some View {
    heading("GitHub")
    if setup.error == nil && setup.verified == nil && !setup.checking {
      Text("Saved destination").font(.headline).foregroundStyle(Hub.muted).padding(.top, 8)
    }
    VStack(alignment: .leading, spacing: 16) {
      VStack(spacing: 0) {
        row("Repository", "book.closed", value: repo.displayName)
        HubRule()
        row("Branch", "arrow.triangle.branch", value: repo.branch)
        HubRule()
        row("Folder", "folder", value: "inbox/")
      }.padding(.horizontal, 16).hubPanel(padding: 0)
      pendingNotice
      VStack(spacing: 0) {
        Button {
          lookup = Task { await setup.checkConnection() }
        } label: {
          row(setup.checking ? "Checking…" : "Check connection", "checkmark.circle")
        }.disabled(setup.checking)
        HubRule()
        Button {
          discover(saved: true)
        } label: {
          row("Change repository", "folder")
        }
        HubRule()
        Button {
          lookup?.cancel()
          setup.editToken()
        } label: {
          row("Update token", "key")
        }
      }.padding(.horizontal, 16).hubPanel(padding: 0)
      if let error = setup.error {
        VStack(alignment: .leading, spacing: 6) {
          Label(
            error == .offline ? "Can’t reach GitHub" : "Connection issue",
            systemImage: "xmark.circle"
          )
          .font(.headline).foregroundStyle(Hub.error)
          Text(error.message).font(.subheadline).foregroundStyle(Hub.muted)
        }.hubPanel()
      } else if let verified = setup.verified {
        VStack(alignment: .leading, spacing: 6) {
          Label("Private repository verified", systemImage: "checkmark.circle")
            .font(.headline).foregroundStyle(Hub.success)
          Text(verbatim: "ID \(verified.id) · \(verified.displayName) · \(verified.branch)")
          Text("Write access is unverified until you save a note.")
        }.font(.footnote).foregroundStyle(Hub.muted).hubPanel()
      }
      VStack(spacing: 6) {
        Text(
          "The app and share extension use the same token. Disconnecting leaves your notes in GitHub."
        )
        .font(.subheadline).foregroundStyle(Hub.muted)
        Button("Disconnect repository") {
          lookup?.cancel()
          lookup = Task {
            await setup.refreshPending()
            guard !Task.isCancelled, setup.page == .connected else { return }
            confirmDisconnect = true
          }
        }.font(.headline).foregroundStyle(Hub.error).frame(maxWidth: .infinity, minHeight: 44)
      }
      Toggle(isOn: $allowLarge) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Allow large attachments").font(.callout.weight(.medium))
          Text("40 MB in Uplink · 10 MB in Share").font(.footnote).foregroundStyle(Hub.muted)
          if allowLarge {
            Text(
              "Large files use more data and repository space. Keep your iPhone unlocked during upload."
            )
            .font(.footnote).foregroundStyle(Hub.muted)
          }
        }
      }.tint(Hub.success).hubPanel(padding: 12)
      HelpLinks()
    }.padding(.top, 16)
      .task { await setup.refreshPending() }
  }
}

/// Setup, connected Settings and the demo all need a route to the policy and support.
struct HelpLinks: View {
  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 24) { items }.fixedSize(horizontal: true, vertical: false)
      VStack(spacing: 0) { items }
    }
    .font(.subheadline)
    .frame(maxWidth: .infinity)
    .padding(.top, 8)
  }

  @ViewBuilder private var items: some View {
    if let site = URL(string: "https://valtteriluomapareto.github.io/uplink/") {
      Link(destination: site.appending(path: "privacy/")) {
        Text("Privacy Policy").underline().frame(minHeight: 44)
      }
      Link(destination: site.appending(path: "support/")) {
        Text("Support").underline().frame(minHeight: 44)
      }
    }
  }
}
