import Foundation
import KnowledgeHubCore
import Observation

struct PendingCaptures {
  let count: Int
  let repositories: [Repository]
  let hasUnreadable: Bool

  init(entries: [QueueEntry] = [], hasUnreadable: Bool = false) {
    let pending = entries.filter { $0.state != .saved }
    count = pending.count
    repositories = pending.reduce(into: []) { result, item in
      if !result.contains(item.repository) { result.append(item.repository) }
    }
    self.hasUnreadable = hasUnreadable
  }

  var summary: String? {
    guard !repositories.isEmpty || hasUnreadable else { return nil }
    var lines: [String] = []
    if !repositories.isEmpty {
      lines.append(count == 1 ? "1 pending capture" : "\(count) pending captures")
      lines += repositories.map { "\($0.displayName) · \($0.branch)" }
    }
    if hasUnreadable {
      lines.append("Some records couldn’t be read. More captures may be pending.")
    }
    return lines.joined(separator: "\n")
  }
}

@MainActor @Observable
final class RepositorySetup {
  enum Page { case connected, token, loading, picker, failed }
  private(set) var page: Page
  private(set) var repository: Repository?
  private(set) var choices: RepositoryChoices?
  private(set) var error: CaptureFailure?
  private(set) var committing = false
  var selection: Repository?
  private(set) var verified: Repository?
  private var checkID: UUID?
  var checking: Bool { checkID != nil }

  private(set) var pending = PendingCaptures()

  func refreshPending() async {
    let snapshot = try? await service.snapshot()
    guard !Task.isCancelled else { return }
    pending = PendingCaptures(
      entries: snapshot?.entries ?? [], hasUnreadable: snapshot?.hasUnreadable ?? true)
  }

  func open(_ intent: SettingsIntent) async {
    guard !Task.isCancelled, page == .connected else { return }
    switch intent {
    case .open: break
    case .updateToken, .connect: editToken()
    case .changeRepository: await discover(useSaved: true)
    case .checkConnection: await checkConnection()
    }
  }

  func checkConnection() async {
    guard page == .connected, let repository, !checking, !committing else { return }
    let id = UUID()
    checkID = id
    defer { if checkID == id { checkID = nil } }
    verified = nil
    error = nil
    do {
      let result = try await service.checkConnection(repository)
      guard checkID == id, !Task.isCancelled else { return }
      verified = result
    } catch {
      guard checkID == id, !Task.isCancelled else { return }
      self.error = error as? CaptureFailure ?? .unavailable
    }
  }

  private var attempt: DiscoveryAttempt?
  private var input = ""
  var token: String {
    get { input }
    set {
      if attempt != nil { editToken() }
      input = newValue
    }
  }
  var revealed = false
  private let service: InboxService
  private var usingSavedToken = false
  var needsToken: Bool { !usingSavedToken && token.isEmpty }

  init(repository: Repository?, service: InboxService = .shared) {
    self.repository = repository
    self.service = service
    page = repository == nil ? .token : .connected
  }

  private func endAttempt() {
    checkID = nil
    verified = nil
    attempt?.cancel()
    attempt = nil
    choices = nil
    selection = nil
  }

  func dismiss() {
    endAttempt()
    revealed = false
    input = ""
    page = repository == nil ? .token : .connected
  }

  func editToken() {
    dismiss()
    error = nil
    usingSavedToken = false
    page = .token
  }

  func back() {
    let returnToAccount = repository != nil && (page == .token || usingSavedToken)
    editToken()
    if returnToAccount { page = .connected }
  }

  func discover(useSaved: Bool = false) async {
    guard !committing, page != .loading, !Task.isCancelled else { return }
    if page == .connected || page == .token { usingSavedToken = useSaved }
    guard !needsToken else {
      editToken()
      return
    }
    endAttempt()
    let attempt = DiscoveryAttempt()
    self.attempt = attempt
    revealed = false
    page = .loading
    error = nil
    do {
      let result = try await service.discover(
        token: usingSavedToken ? nil : token, attempt: attempt)
      guard self.attempt === attempt else { return }
      if !result.repositories.isEmpty { await refreshPending() }
      guard self.attempt === attempt else { return }
      try Task.checkCancellation()
      if !result.repositories.isEmpty { input = "" }
      choices = result
      selection = result.initialSelection
      page = .picker
    } catch {
      fail(error, for: attempt)
    }
  }

  private func fail(_ error: Error, for attempt: DiscoveryAttempt) {
    guard self.attempt === attempt else { return }
    if error is CancellationError || Task.isCancelled {
      back()
      return
    }
    endAttempt()
    self.error = error as? CaptureFailure ?? .unavailable
    page = .failed
  }

  func connect() async {
    guard let selection, let choices, let attempt, !committing, page == .picker else { return }
    committing = true
    defer { committing = false }
    do {
      let result = try await service.connect(selection, from: choices)
      guard self.attempt === attempt else { return }
      repository = result
      editToken()
      page = .connected
    } catch {
      fail(error, for: attempt)
    }
  }

  func disconnect() async {
    guard !committing, page == .connected else { return }
    endAttempt()
    committing = true
    defer { committing = false }
    do {
      try await service.disconnect()
      repository = nil
      editToken()
    } catch { self.error = .keychain }
  }
}
