import Foundation
import os
import Testing
@testable import KnowledgeHubCore

private let repo = Repository(id: 7, fullName: "example/notes", branch: "main")
private let metadata =
  #"{"id":7,"full_name":"example/notes","private":true,"visibility":"private","default_branch":"main"}"#

// Intercept every URL, including any unexpected redirect or pagination destination.
private final class Stub: URLProtocol, @unchecked Sendable {
  struct Reply: Sendable {
    var status = 200
    var headers: [String: String] = [:]
    var url: URL?
    var body: [Data] = []
    var interrupted = false
  }

  struct Script {
    var replies: [Reply]
    var requests: [String] = []
  }

  static let script = OSAllocatedUnfairLock(initialState: Script(replies: []))

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    let next = Self.script.withLock { state -> Reply? in
      state.requests.append("\(request.httpMethod ?? "") \(request.url?.absoluteString ?? "")")
      guard !state.replies.isEmpty else { return nil }
      return state.replies.removeFirst()
    }
    guard let next, let url = next.url ?? request.url,
      let response = HTTPURLResponse(
        url: url, statusCode: next.status, httpVersion: nil, headerFields: next.headers)
    else {
      client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
      return
    }
    if let location = next.headers["Location"], let destination = URL(string: location) {
      client?.urlProtocol(
        self, wasRedirectedTo: URLRequest(url: destination), redirectResponse: response)
    }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    for data in next.body { client?.urlProtocol(self, didLoad: data) }
    if next.interrupted {
      client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
    } else {
      client?.urlProtocolDidFinishLoading(self)
    }
  }
}

@Suite(.serialized)
struct TransportTests {
  private func client(_ replies: [Stub.Reply]) -> GitHubClient {
    Stub.script.withLock { $0 = Stub.Script(replies: replies) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Stub.self]
    return GitHubClient(configuration: config)
  }

  private var requests: [String] { Stub.script.withLock { $0.requests } }
  private let api = "https://api.github.com"
  private let page = "GET https://api.github.com/user/repos?visibility=private&per_page=100&page="

  @Test func resourceTimeouts() {
    let (regular, transfers) = GitHubClient.sessions(configuration: .ephemeral)
    #expect(regular.configuration.timeoutIntervalForResource == 30)
    #expect(transfers.configuration.timeoutIntervalForResource == 900)
  }

  @Test func stopsRedirectBeforeAnotherRequest() async {
    let client = client([.init(status: 302, headers: ["Location": "https://other.invalid/repos"])])
    await #expect(throws: CaptureFailure.unsafeDestination) {
      _ = try await client.repositories(token: "fixture")
    }
    #expect(requests == [page + "1"])
  }

  @Test func rejectsDataFromAnotherResponseURL() async throws {
    let wrong = try #require(URL(string: "https://other.invalid/repos"))
    let client = client([.init(url: wrong, body: [Data("[\(metadata)]".utf8)])])
    await #expect(throws: CaptureFailure.offline) {
      _ = try await client.repositories(token: "fixture")
    }
    #expect(requests == [page + "1"])
  }

  @Test func usesLinkRelationButBuildsOwnNextPage() async throws {
    let client = client([
      .init(
        headers: ["Link": #"<https://other.invalid/repos>; rel="next""#], body: [Data("[]".utf8)]),
      .init(body: [Data("[\(metadata)]".utf8)]),
    ])
    #expect(try await client.repositories(token: "fixture") == [repo])
    #expect(requests == [page + "1", page + "2"])
  }

  enum Download: CaseIterable { case match, changed, short, overlong, interrupted }

  @Test(arguments: Download.allCases)
  func verifiesStreamBeforePublishing(_ download: Download) async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let input = dir.appending(path: "sample.bin")
    let block = Data(repeating: 3, count: 64 * 1024)
    try (block + Data([4])).write(to: input)
    let queue = CaptureQueue(directory: dir)
    let file = try queue.stage(input, as: .file)
    let note = try InboxNote(capture: Capture(attachment: file), repository: repo)
    try queue.enqueue(note)

    let chunks: [Data] =
      switch download {
      case .match: [block, Data([4])]
      case .changed: [block, Data([5])]
      case .short, .interrupted: [block]
      case .overlong: [block, Data([4, 5])]
      }
    let sha = String(repeating: "a", count: 40)
    let receipt = #"{"content":{"path":"\#(note.path)"},"commit":{"sha":"\#(sha)"}}"#
    let check = Stub.Reply(body: [Data(metadata.utf8)])
    let progress = OSAllocatedUnfairLock(initialState: [Int]())
    let client = client([
      check, .init(status: 404), check, .init(status: 201),
      .init(body: chunks, interrupted: download == .interrupted),
      check, .init(status: 201, body: [Data(receipt.utf8)]),
    ]).reportingProgress { percent in progress.withLock { $0.append(percent) } }
    let result = await queue.deliver(note.id, client: client) {
      GitHubAccount(repository: repo, token: "fixture")
    }
    let base = api + "/repos/example/notes"
    let asset = base + "/contents/inbox/" + file.info.relativePath(note.id)
    var expected = [
      "GET \(base)", "GET \(asset)?ref=main", "GET \(base)", "PUT \(asset)",
      "GET \(asset)?ref=main",
    ]
    switch download {
    case .match:
      let updates = progress.withLock { $0 }
      #expect(updates.contains { $0 > 56 })
      #expect(updates.allSatisfy { $0 < 100 })
      #expect(result == .saved(commit: sha))
      expected += ["GET \(base)", "PUT \(base)/contents/\(note.path)"]
    case .interrupted: #expect(result == .unconfirmed)
    default: #expect(result == .conflict)
    }
    #expect(requests == expected)
  }
}
