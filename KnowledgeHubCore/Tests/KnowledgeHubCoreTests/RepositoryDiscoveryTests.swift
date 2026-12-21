import Foundation
import Testing
@testable import KnowledgeHubCore

private let record =
  #"{"id":7,"full_name":"ava/notes","private":true,"visibility":"private","default_branch":"main"}"#
private let selected = Repository(id: 7, fullName: "ava/notes", branch: "main")

private func page(_ body: String, next: Bool = false) -> GitHubClient.Response {
  GitHubClient.Response(status: 200, data: Data("[\(body)]".utf8), hasNext: next)
}

private func records(_ count: Int) -> String {
  (1...count).map {
    """
    {"id":\($0),"full_name":"team/r\($0)","private":true,"visibility":"private","default_branch":"trunk"}
    """
  }.joined(separator: ",")
}

private actor Pages {
  var requests: [URLRequest] = []
  var responses: [GitHubClient.Response]
  init(_ responses: [GitHubClient.Response]) { self.responses = responses }
  func next(_ request: URLRequest) throws -> GitHubClient.Response {
    requests.append(request)
    guard !responses.isEmpty else { throw URLError(.badServerResponse) }
    return responses.removeFirst()
  }
  nonisolated var client: GitHubClient {
    GitHubClient { request in try await self.next(request) }
  }
}

struct RepositoryDiscoveryTests {
  @Test func onlyEligiblePrivateRepositories() async throws {
    let list = [
      record, record,
      record.replacingOccurrences(of: "ava/notes", with: "../notes").replacingOccurrences(
        of: "7", with: "9"),
      record.replacingOccurrences(of: "true", with: "false").replacingOccurrences(
        of: "7", with: "10"),
      record.replacingOccurrences(of: "\"private\",", with: "\"internal\",").replacingOccurrences(
        of: "7", with: "11"),
      record.replacingOccurrences(of: "\"main\"", with: "null").replacingOccurrences(
        of: "7", with: "12"),
      record.replacingOccurrences(of: "\"main\"", with: "\"\"").replacingOccurrences(
        of: "7", with: "13"),
      record.replacingOccurrences(of: "\"main\"", with: "\"master\"").replacingOccurrences(
        of: "7", with: "14"
      ).replacingOccurrences(of: "ava/notes", with: "team/notes"),
    ]
    let pages = Pages([page(list.joined(separator: ","))])
    let repos = try await pages.client.repositories(token: "fixture")
    #expect(repos == [selected, Repository(id: 14, fullName: "team/notes", branch: "master")])
    let requests = await pages.requests
    let query = try #require(requests.first)
    #expect(requests.count == 1)
    #expect(query.httpMethod == "GET")
    #expect(query.httpBody == nil)
    #expect(query.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    #expect(
      query.url?.absoluteString
        == "https://api.github.com/user/repos?visibility=private&per_page=100&page=1")
  }

  @Test func followsPagesAndDeduplicatesByID() async throws {
    let pages = Pages([
      page(records(100), next: true),
      page(records(1) + "," + record.replacingOccurrences(of: "7", with: "101")),
    ])
    let repos = try await pages.client.repositories(token: "fixture")
    #expect(repos.count == 101)
    #expect(repos.last?.fullName == "ava/notes")
    let requests = await pages.requests
    #expect(requests.count == 2)
    #expect(
      requests.last?.url?.absoluteString
        == "https://api.github.com/user/repos?visibility=private&per_page=100&page=2")
  }

  @Test func exactPageAndEmptyPageAreComplete() async throws {
    let pages = Pages([page(records(100)), page("")])
    #expect(try await pages.client.repositories(token: "fixture").count == 100)
    #expect(try await pages.client.repositories(token: "fixture").isEmpty)
    #expect(await pages.requests.count == 2)
  }

  @Test func unreadableSecondPageDiscardsFirst() async {
    for (status, failure) in [
      (401, CaptureFailure.authentication), (403, .accessDenied), (302, .unsafeDestination),
      (429, .rateLimited), (200, .unavailable),
    ] {
      let pages = Pages([
        page(record, next: true), .init(status: status, data: Data("unexpected".utf8)),
      ])
      await #expect(throws: failure) { try await pages.client.repositories(token: "fixture") }
      #expect(await pages.requests.count == 2)
    }
  }

  @Test func noCredentialsInRequestsForInvalidTokens() async {
    let pages = Pages([])
    for token in ["", "  ", "abc\nheader", "test token"] {
      await #expect(throws: CaptureFailure.invalidSettings) {
        try await pages.client.repositories(token: token)
      }
    }
    #expect(await pages.requests.isEmpty)
  }

  @Test func connectionRechecksIdentityBranchAndPrivacy() async {
    for (key, value, error) in [
      ("7", "8", CaptureFailure.destinationChanged), ("main", "trunk", .destinationChanged),
      ("true", "false", .unsafeDestination),
    ] {
      let metadata = record.replacingOccurrences(of: key, with: value)
      let pages = Pages([.init(status: 200, data: Data(metadata.utf8))])
      await #expect(throws: error) {
        try await pages.client.connect(repository: selected, token: "fixture")
      }
      let requests = await pages.requests
      #expect(requests.map(\.httpMethod) == ["GET"])
      #expect(requests.first?.url?.path == "/repos/ava/notes")
    }
  }

  @Test func linkHeadersIdentifyNextWithoutFollowingArbitraryHosts() {
    #expect(
      GitHubClient.Response.hasNextPage(
        #"<https://example.org/?page=99>; rel="next", <https://example.org/>; rel="last""#))
    #expect(!GitHubClient.Response.hasNextPage(#"<https://example.org/>; rel="prev""#))
    #expect(!GitHubClient.Response.hasNextPage(nil))
  }
}
