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
  var token = ""
  var revealed = false
  private let service: InboxService
  private var usingSavedToken = false

  init(repository: Repository?, service: InboxService = InboxService()) {
    self.repository = repository
    self.service = service
    page = repository == nil ? .token : .connected
  }

  func editToken() {
    revealed = false
    choices = nil
    selection = nil
    error = nil
    usingSavedToken = false
    page = .token
  }

  func back() {
    let returnToAccount = repository != nil && (page == .token || usingSavedToken)
    editToken()
    if returnToAccount {
      token = ""
      page = .connected
    }
  }

  func discover(useSaved: Bool = false) async {
    guard !committing, page != .loading, !Task.isCancelled else { return }
    if page == .connected || page == .token { usingSavedToken = useSaved }
    revealed = false
    page = .loading
    error = nil
    selection = nil
    choices = nil
    do {
      let result = try await service.discover(token: usingSavedToken ? nil : token)
      guard page == .loading, !Task.isCancelled else { return }
      choices = result
      selection = result.initialSelection
      page = .picker
    } catch {
      guard page == .loading, !Task.isCancelled else { return }
      self.error = error as? CaptureFailure ?? .unavailable
      page = .failed
    }
  }

  func connect() async {
    guard let selection, let choices, !committing, page == .picker else { return }
    committing = true
    defer { committing = false }
    do {
      repository = try await service.connect(selection, from: choices)
      editToken()
      token = ""
      page = .connected
    } catch {
      self.error = error as? CaptureFailure ?? .unavailable
      page = .failed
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
      token = ""
    } catch { self.error = .keychain }
  }
}
