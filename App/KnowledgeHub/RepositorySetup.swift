import Foundation
import KnowledgeHubCore
import Observation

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
  private(set) var checking = false

  func checkConnection() async {
    guard page == .connected, let repository, !checking, !committing else { return }
    checking = true
    defer { checking = false }
    verified = nil
    error = nil
    do {
      let result = try await service.checkConnection(repository)
      guard self.repository == result, page == .connected, !Task.isCancelled else { return }
      verified = result
    } catch {
      guard self.repository == repository, page == .connected, !Task.isCancelled else { return }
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
    verified = nil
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
    verified = nil
    revealed = false
    page = .loading
    error = nil
    do {
      let result = try await service.discover(
        token: usingSavedToken ? nil : token, attempt: attempt)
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
    committing = true
    defer { committing = false }
    do {
      try await service.disconnect()
      repository = nil
      editToken()
    } catch { self.error = .keychain }
  }
}
