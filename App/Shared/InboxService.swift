import Foundation
import KnowledgeHubCore

struct RepositoryChoices: Sendable {
  fileprivate let id: UUID
  let repositories: [Repository]

  var initialSelection: Repository? {
    repositories.count == 1 ? repositories.first : nil
  }
}

/// One setup session per settings flow. Only Connect persists the pending token.
actor InboxService {
  private let keychain: AccountKeychain
  private let client: GitHubClient
  private var discoveryID: UUID?
  private var pendingToken: String?
  private var connecting: UUID?

  init(keychain: AccountKeychain = .shared, client: GitHubClient = GitHubClient()) {
    self.keychain = keychain
    self.client = client
  }

  func destination() async throws -> Repository? {
    try await keychain.read()?.repository
  }

  /// Supply a new token to connect or replace credentials. Omit it to switch repos.
  func discover(token: String? = nil) async throws -> RepositoryChoices {
    cancelDiscovery()
    let id = UUID()
    discoveryID = id
    do {
      let credential: String
      if let token {
        credential = token.trimmingCharacters(in: .whitespacesAndNewlines)
      } else {
        guard let saved = try await keychain.read() else { throw CaptureFailure.unconfigured }
        credential = saved.token
      }
      try checkCurrent(id)
      let repositories = try await client.repositories(token: credential)
      try checkCurrent(id)
      if !repositories.isEmpty { pendingToken = credential }
      return RepositoryChoices(id: id, repositories: repositories)
    } catch {
      try checkCurrent(id)
      throw error
    }
  }

  private func checkCurrent(_ id: UUID) throws {
    try Task.checkCancellation()
    guard discoveryID == id else { throw CancellationError() }
  }

  /// Invalidate outstanding discovery and confirmation when editing the token or leaving setup.
  func cancelDiscovery() {
    discoveryID = nil
    pendingToken = nil
    connecting = nil
  }

  func connect(_ repository: Repository, from choices: RepositoryChoices) async throws -> Repository
  {
    guard let token = pendingToken, discoveryID == choices.id, connecting == nil,
      choices.repositories.contains(repository)
    else { throw CancellationError() }
    connecting = choices.id
    defer { if connecting == choices.id { connecting = nil } }
    do {
      let account = try await client.connect(repository: repository, token: token)
      try checkCurrent(choices.id)
      try await keychain.store(account)
      try checkCurrent(choices.id)
      cancelDiscovery()
      return account.repository
    } catch {
      try checkCurrent(choices.id)
      throw error
    }
  }

  func disconnect() async throws {
    cancelDiscovery()
    try await keychain.remove()
  }

  func submit(_ note: InboxNote, recheck: Bool) async -> SaveOutcome {
    do {
      guard let account = try await keychain.read() else { return .failed(.unconfigured) }
      return await client.save(note, using: account, recheck: recheck)
    } catch { return .failed(.keychain) }
  }
}
