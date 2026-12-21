import Foundation
import Testing
@testable import KnowledgeHub
@testable import KnowledgeHubCore

private let repoJSON =
  #"{"id":7,"full_name":"ava/notes","private":true,"visibility":"private","default_branch":"main"}"#
private let original = GitHubAccount(
  repository: Repository(id: 3, fullName: "ava/old", branch: "main"), token: "previous")

private func reply(_ request: URLRequest) -> GitHubClient.Response {
  let payload = request.url?.path == "/user/repos" ? "[\(repoJSON)]" : repoJSON
  return .init(status: 200, data: Data(payload.utf8))
}

struct RepositorySetupTests {
  @Test func selectionIsExplicitAndCanReuseSavedToken() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    let client = GitHubClient { request in
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
      #expect(request.httpMethod == "GET")
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client)
    let choices = try await service.discover(token: "  fixture\n")
    let match = try #require(choices.initialSelection)
    #expect(try await store.read() == nil)
    #expect(try await service.connect(match, from: choices) == match)
    #expect(try await store.read()?.token == "fixture")
    let again = try await service.discover()
    #expect(again.repositories == [match])
    try await service.disconnect()
    await #expect(throws: CancellationError.self) { try await service.connect(match, from: again) }
    #expect(try await store.read() == nil)
  }

  @Test func failedOrCancelledChangePreservesAccount() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    try await store.store(original)
    let client = GitHubClient { request in
      if request.url?.path == "/user/repos" { return reply(request) }
      return .init(status: 401, data: Data())
    }
    let service = InboxService(keychain: store, client: client)
    let choices = try await service.discover(token: "new")
    let match = try #require(choices.initialSelection)
    await #expect(throws: CaptureFailure.authentication) {
      try await service.connect(match, from: choices)
    }
    await service.cancelDiscovery()
    await #expect(throws: CancellationError.self) {
      try await service.connect(match, from: choices)
    }
    #expect(try await store.read()?.repository == original.repository)
    #expect(try await store.read()?.token == "previous")
    try await store.remove()
  }

  @Test(arguments: [true, false]) func laterTokenSupersedesSlowDiscovery(staleFailure: Bool)
    async throws
  {
    let store = AccountKeychain(service: "test-\(UUID())")
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    let client = GitHubClient { request in
      if request.value(forHTTPHeaderField: "Authorization") == "Bearer first" {
        signal.yield()
        for await _ in resume { break }
        if staleFailure { return .init(status: 401, data: Data()) }
      }
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client)
    let task = Task { try await service.discover(token: "first") }
    for await _ in started { break }
    let latest = try await service.discover(token: "second")
    release.finish()
    await #expect(throws: CancellationError.self) { try await task.value }
    let chosen = try #require(latest.initialSelection)
    _ = try await service.connect(chosen, from: latest)
    #expect(try await store.read()?.token == "second")
    try await store.remove()
  }

  @Test(arguments: [true, false]) func doubleConnectDoesNotStartAnotherRequest(staleFailure: Bool)
    async throws
  {
    let store = AccountKeychain(service: "test-\(UUID())")
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    let client = GitHubClient { request in
      if request.url?.path != "/user/repos" {
        signal.yield()
        for await _ in resume { break }
        if staleFailure { return .init(status: 401, data: Data()) }
      }
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client)
    let choices = try await service.discover(token: "candidate")
    let chosen = try #require(choices.initialSelection)
    let task = Task { try await service.connect(chosen, from: choices) }
    for await _ in started { break }
    await #expect(throws: CancellationError.self) {
      try await service.connect(chosen, from: choices)
    }
    try await service.disconnect()
    release.finish()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try await store.read() == nil)
  }
}

extension RepositorySetupTests {
  @Test(arguments: [0, 2]) func noAutomaticChoiceForEmptyOrMultiple(count: Int) async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    let client = GitHubClient { _ in
      let second = repoJSON.replacingOccurrences(of: "ava/notes", with: "team/notes")
        .replacingOccurrences(of: "7", with: "8")
      let data = count == 0 ? "[]" : "[\(repoJSON),\(second)]"
      return .init(status: 200, data: Data(data.utf8))
    }
    let service = InboxService(keychain: store, client: client)
    let choices = try await service.discover(token: "fixture")
    #expect(choices.repositories.count == count)
    #expect(choices.initialSelection == nil)
    await #expect(throws: CancellationError.self) {
      try await service.connect(original.repository, from: choices)
    }
    #expect(try await store.read() == nil)
  }
}
