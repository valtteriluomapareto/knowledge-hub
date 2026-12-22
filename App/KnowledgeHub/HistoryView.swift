import KnowledgeHubCore
import SwiftUI

struct HistoryView: View {
  let session: SaveSession
  @State var history: CaptureHistory
  var onDiscard: (UUID) -> Void = { _ in }
  @State private var selected: QueueEntry?
  @State private var discardFailed = false
  @State private var cleanupPending = false
  @State private var confirmClear = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase

  var body: some View {
    HubPage {
      HStack {
        Text("History").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
        Spacer()
        RoundButton(title: "Close history", icon: "xmark") { dismiss() }
      }.padding(.top, 24).padding(.bottom, 24)
      if history.failed {
        VStack(alignment: .leading, spacing: 8) {
          Label("Couldn’t update history", systemImage: "xmark.circle")
            .font(.headline).foregroundStyle(Hub.error)
          Text("Unlock this iPhone and try again.").font(.subheadline).foregroundStyle(Hub.muted)
        }.hubPanel().padding(.bottom, 16)
      }
      if !history.loaded {
        ProgressView().frame(maxWidth: .infinity)
      } else if history.items.isEmpty && !history.failed {
        Spacer()
        VStack(spacing: 16) {
          Image(systemName: "square.and.arrow.down").font(.largeTitle)
            .frame(width: 82, height: 82).background(Hub.panel, in: Circle())
          Text("No captures yet").font(.title2.bold())
          Text("Notes saved or queued on this iPhone will appear here.")
            .foregroundStyle(Hub.muted)
        }.padding(.horizontal, 24).multilineTextAlignment(.center).frame(maxWidth: .infinity)
        Spacer()
      } else {
        LazyVStack(alignment: .leading, spacing: 12) {
          ForEach(history.items) { item in
            HistoryRow(
              item: item, busy: history.retrying.contains(item.id),
              discard: {
                selected = item
              }
            ) {
              Task { await history.retry(item.id, session: session) }
            }
          }
        }
        if history.items.contains(where: { $0.state == .saved }) {
          Button("Clear completed history", systemImage: "trash") { confirmClear = true }
            .disabled(history.clearing)
            .font(.headline).foregroundStyle(Hub.error).frame(maxWidth: .infinity, minHeight: 44)
            .padding(
              .vertical, 12)
        }
      }
    }
    .background(Hub.canvas.ignoresSafeArea())
    .presentationDragIndicator(.visible)
    .confirmationDialog(
      "Clear completed history?", isPresented: $confirmClear, titleVisibility: .visible
    ) {
      Button("Clear completed history", role: .destructive) {
        Task { await history.clear(session) }
      }
    } message: {
      Text(
        "Only saved receipts on this iPhone will be removed. Pending captures and files in GitHub will stay where they are."
      )
    }
    .alert(
      "Discard from iPhone?",
      isPresented: Binding(
        get: { selected != nil }, set: { if !$0 { selected = nil } }
      ), presenting: selected
    ) { item in
      Button("Keep capture", role: .cancel) {}
      Button(
        item.isUnsent
          ? item.attachment == nil ? "Discard capture" : "Discard capture and file"
          : "Discard anyway", role: .destructive
      ) {
        Task {
          let result = await history.discard(item, session: session)
          if result == .blocked {
            discardFailed = true
          } else {
            onDiscard(item.id)
            cleanupPending = result == .cleanupPending
          }
        }
      }
    } message: { item in
      let file = item.attachment.map { " and its \($0.label) attachment" } ?? ""
      let destination = "\(item.repository.displayName) · \(item.repository.branch)"
      Text(
        item.isUnsent
          ? "This removes the unsent note\(file) for \(destination) from this iPhone. Uplink won’t retry it. Files on GitHub will stay where they are."
          : "Uplink couldn’t confirm that this note\(file) reached GitHub. This may be your only copy. Check \(item.path) in \(destination) first. Uplink won’t retry it. Files on GitHub will stay where they are."
      )
    }
    .alert("Couldn’t finish discarding", isPresented: $discardFailed) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(
        "Check History again. An upload may have started or the local record may be unavailable.")
    }
    .alert("Capture discarded", isPresented: $cleanupPending) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Uplink won’t retry this upload. Its local attachment couldn’t be removed yet.")
    }
    .announceResult(
      history.announcement,
      active: phase == .active && selected == nil && !confirmClear && !discardFailed
        && !cleanupPending
    )
    .task(id: phase) {
      guard phase == .active else { return }
      while !Task.isCancelled {
        await history.reload(session)
        do { try await Task.sleep(for: .seconds(3)) } catch { return }
      }
    }
  }
}

struct HistoryRow: View {
  let item: QueueEntry
  let busy: Bool
  let discard: () -> Void
  let retry: () -> Void

  private var status: (String, String, Color) {
    switch item.state {
    case .queued: ("Queued", "clock", Hub.warning)
    case .uploading: ("Uploading", "arrow.up.circle", Hub.ink)
    case .saved: ("Saved", "checkmark.circle", Hub.success)
    case .paused: ("Paused", "pause.circle", Hub.warning)
    case .failed: ("Failed", "xmark.circle", Hub.error)
    case .conflicted: ("File conflict", "exclamationmark.triangle", Hub.error)
    case .unconfirmed: ("Unconfirmed", "questionmark.circle", Hub.warning)
    }
  }

  private var guidance: String? {
    switch item.state {
    case .queued: return item.reason == nil ? "Keep Uplink open to resume." : nil
    case .uploading: return "An interrupted upload can take up to two minutes to resume."
    case .saved: return nil
    case .conflicted:
      return busy || item.isCheckingConflict(at: Date()) ? nil : ConflictCheck.guidance
    case .unconfirmed: return "Check the original path and upload if missing."
    case .paused, .failed:
      if item.reason == .authentication || item.reason == .accessDenied {
        return "Check access to this repository in Settings → Update token, then retry."
      }
      return item.reason?.message
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ViewThatFits(in: .horizontal) {
        HStack {
          badge.fixedSize()
          Spacer()
          date.fixedSize()
        }
        VStack(alignment: .leading, spacing: 6) {
          badge
          date
        }
      }
      ViewThatFits(in: .horizontal) {
        HStack {
          Text(verbatim: item.repository.displayName).font(.headline).fixedSize()
          Spacer()
          branch.fixedSize()
        }
        VStack(alignment: .leading, spacing: 6) {
          Text(verbatim: item.repository.displayName).font(.headline)
          branch
        }
      }
      Text(verbatim: item.path).font(Hub.path).textSelection(.enabled)
        .foregroundStyle(Hub.muted)
      if let path = item.attachmentPath {
        Label(
          item.attachmentVerified == true
            ? "Attachment previously verified" : "Attachment pending verification",
          systemImage: "paperclip"
        ).font(.footnote.weight(.medium))
        Text(verbatim: path).font(Hub.path).textSelection(.enabled).foregroundStyle(
          Hub.muted)
      }
      if let reason = item.reason, [.queued, .unconfirmed, .conflicted].contains(item.state) {
        Text(reason.message).font(.subheadline).foregroundStyle(Hub.warning)
      }
      if let guidance {
        Text(guidance).font(.subheadline).foregroundStyle(Hub.muted)
      }
      if item.uncertain && (item.state == .paused || item.state == .failed) {
        Text("Save unconfirmed. Checking may upload a missing file.").font(
          .subheadline.weight(.medium))
      }
      if !item.isUnsent, item.attachment != nil, item.state != .uploading && item.state != .saved {
        Text(
          "The file may be on GitHub even if the note is missing."
        )
        .font(.subheadline).foregroundStyle(Hub.muted)
      }
      if item.state == .conflicted {
        ConflictCheck(busy: busy || item.isCheckingConflict(at: Date()), retry: retry)
      } else if [.queued, .unconfirmed, .failed, .paused].contains(item.state) {
        Button(action: retry) {
          HStack {
            if busy { ProgressView() }
            Label(
              busy ? "Checking…" : item.uncertain ? "Check and retry" : "Retry",
              systemImage: "arrow.clockwise")
          }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }.disabled(busy)
      }
      if item.canDiscard(at: Date()) {
        Button("Discard from iPhone", role: .destructive, action: discard)
          .foregroundStyle(Hub.error).font(.subheadline.weight(.semibold))
          .frame(minHeight: 44).disabled(busy)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .hubPanel()
    .accessibilityElement(children: .contain)
  }

  private var badge: some View {
    Label(status.0, systemImage: status.1).font(.subheadline.weight(.semibold)).foregroundStyle(
      status.2)
  }
  private var branch: some View {
    Text(verbatim: item.repository.branch)
      .font(.subheadline).foregroundStyle(Hub.muted)
  }

  private var date: some View {
    Text(item.created, format: .dateTime.year().month(.abbreviated).day().hour().minute())
      .font(.footnote).foregroundStyle(Hub.muted)
  }
}
