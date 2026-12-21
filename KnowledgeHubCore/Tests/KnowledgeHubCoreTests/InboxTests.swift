import Foundation
import Testing
@testable import KnowledgeHubCore

private let repo = Repository(id: 47, fullName: "person/notes", branch: "main")
private let account = GitHubAccount(repository: repo, token: "fixture")
private let privateRepo =
  #"{"id":47,"full_name":"person/notes","private":true,"visibility":"private","default_branch":"main"}"#
private let sha = String(repeating: "a", count: 40)

private actor Stub {
  var requests: [URLRequest] = []
  var replies: [(Int, String)]
  init(_ replies: [(Int, String)]) { self.replies = replies }

  func respond(_ request: URLRequest) throws -> (Int, Data) {
    requests.append(request)
    guard !replies.isEmpty else { throw URLError(.badServerResponse) }
    let (status, body) = replies.removeFirst()
    guard status != 0 else { throw URLError(.timedOut) }
    return (status, Data(body.utf8))
  }

  nonisolated var client: GitHubClient {
    GitHubClient { request in
      let (status, data) = try await self.respond(request)
      return GitHubClient.Response(status: status, data: data)
    }
  }
}

private func note() throws -> InboxNote {
  let id = try #require(UUID(uuidString: "550E8400-E29B-41D4-A716-446655440000"))
  return try InboxNote(
    capture: Capture(text: "Hello", comment: "Compare"), repository: repo, id: id,
    created: Date(timeIntervalSince1970: 0))
}

private func readback(_ note: InboxNote, bytes: Data? = nil) -> String {
  let encoded = (bytes ?? note.bytes).base64EncodedString()
  return """
    {"type":"file","encoding":"base64","path":"\(note.path)","content":"\(encoded)\\n"}
    """
}

struct InboxTests {
  @Test func stableDocumentAndPath() throws {
    let draft = try note()
    #expect(draft.path == "inbox/550e8400-e29b-41d4-a716-446655440000.md")
    let expected = """
      ---
      id: "550e8400-e29b-41d4-a716-446655440000"
      created: "1970-01-01T00:00:00Z"
      author: "Manual"
      channel: "ios-app"
      category: null
      ---

      Hello

      Compare

      """
    #expect(draft.bytes == Data(expected.utf8))
  }

  @Test func sourceSurvivesEditsAndTextStaysOutsideMetadata() throws {
    let source = try #require(URL(string: "https://example.org/a?q=%22&n=2#part"))
    var capture = Capture(text: source.absoluteString, comment: "one\n\n🚲", sourceURL: source)
    capture.text = "---\ntitle: 'edited'"
    let draft = try InboxNote(capture: capture, repository: repo)
    let markdown = String(decoding: draft.bytes, as: UTF8.self)
    #expect(markdown.contains("source_url: \"\(source.absoluteString)\"\n"))
    #expect(markdown.hasSuffix("\n---\n\n---\ntitle: 'edited'\n\none\n\n🚲\n"))
    #expect(capture.markdown == "---\ntitle: 'edited'\n\none\n\n🚲")
  }

  @Test func rejectsInvalidCaptures() {
    for capture in [
      Capture(), Capture(comment: "only"),
      Capture(text: "file", sourceURL: URL(fileURLWithPath: "/tmp/example")),
    ] {
      #expect(throws: CaptureFailure.invalidCapture) {
        try InboxNote(capture: capture, repository: repo)
      }
    }
  }

  @Test func configurationValidatesInputWithoutSendingInvalidRequests() async throws {
    let stub = Stub([(200, privateRepo)])
    for name in ["", "a/b", "..", "%2e", "a?q", "a\nb"] {
      await #expect(throws: CaptureFailure.invalidSettings) {
        try await stub.client.connect(
          repository: Repository(id: 47, fullName: "person/\(name)", branch: "main"),
          token: "fixture")
      }
    }
    await #expect(throws: CaptureFailure.invalidSettings) {
      try await stub.client.connect(repository: repo, token: " ")
    }
    let result = try await stub.client.connect(repository: repo, token: "fixture")
    #expect(result.repository == repo)
    #expect(await stub.requests.count == 1)
    #expect(!String(reflecting: result).contains("fixture"))
  }

  @Test func unsafeMetadataNeverReceivesContent() async throws {
    let draft = try note()
    for response in [
      (200, privateRepo.replacingOccurrences(of: "true", with: "false")),
      (200, privateRepo.replacingOccurrences(of: "47", with: "48")),
      (200, privateRepo.replacingOccurrences(of: "main", with: "other")),
      (200, privateRepo.replacingOccurrences(of: "person/notes", with: "someone/notes")),
      (200, privateRepo.replacingOccurrences(of: "\"private\"", with: "\"public\"")),
      (200, "{}"), (301, ""), (401, ""), (403, ""), (404, ""), (0, ""),
    ] {
      let stub = Stub([response])
      let outcome = await stub.client.save(draft, using: account)
      guard case .failed = outcome else {
        Issue.record("Expected preflight to fail")
        continue
      }
      let requests = await stub.requests
      #expect(requests.count == 1)
      #expect(requests.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil })
    }
  }

  @Test func createsOnlyWithNoContentInCommitMessage() async throws {
    let draft = try note()
    let stub = Stub([
      (200, privateRepo),
      (
        201,
        """
        {"content":{"path":"\(draft.path)"},"commit":{"sha":"\(sha)"}}
        """
      ),
    ])
    let outcome = await stub.client.save(draft, using: account)
    #expect(outcome == .saved(commit: sha))
    let requests = await stub.requests
    #expect(requests.map(\.httpMethod) == ["GET", "PUT"])
    let put = try #require(requests.last)
    #expect(
      put.url?.absoluteString == "https://api.github.com/repos/person/notes/contents/\(draft.path)")
    #expect(put.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    let json = try JSONSerialization.jsonObject(with: #require(put.httpBody))
    let body = try #require(json as? [String: String])
    #expect(body["sha"] == nil)
    #expect(body["branch"] == "main")
    #expect(body["content"] == draft.bytes.base64EncodedString())
    #expect(body["message"] == "Save inbox note")
  }

  @Test func lostReplyOrUnexpectedSuccessChecksSameFile() async throws {
    let draft = try note()
    for code in [0, 200, 201, 409, 422, 503] {
      let stub = Stub([(200, privateRepo), (code, "{}"), (200, readback(draft))])
      #expect(await stub.client.save(draft, using: account) == .saved(commit: nil))
      let requests = await stub.requests
      #expect(requests.map(\.httpMethod) == ["GET", "PUT", "GET"])
      #expect(requests.last?.url?.absoluteString.hasSuffix("/\(draft.path)?ref=main") == true)
    }
  }

  @Test func conflictsAndUncertaintyNeverOverwrite() async throws {
    let draft = try note()
    let conflict = Stub([
      (200, privateRepo), (409, ""), (200, readback(draft, bytes: Data("other".utf8))),
    ])
    #expect(await conflict.client.save(draft, using: account) == .conflict)
    for check in [(404, ""), (403, ""), (200, "{}"), (0, "")] {
      let stub = Stub([(200, privateRepo), (0, ""), check])
      #expect(await stub.client.save(draft, using: account) == .unconfirmed)
      #expect(await stub.requests.count == 3)
    }
  }

  @Test func uncertainRetryChecksBeforeWriting() async throws {
    let draft = try note()
    let stub = Stub([(200, privateRepo), (200, readback(draft))])
    #expect(await stub.client.save(draft, using: account, recheck: true) == .saved(commit: nil))
    #expect(await stub.requests.map(\.httpMethod) == ["GET", "GET"])
    let unavailable = Stub([(200, privateRepo), (0, "")])
    #expect(await unavailable.client.save(draft, using: account, recheck: true) == .unconfirmed)
    #expect(await unavailable.requests.count == 2)
  }
}

extension InboxTests {
  @Test func explicitRetryAfterMissingFileUsesOriginalBytesAndPath() async throws {
    let draft = try note()
    let receipt = """
      {"content":{"path":"\(draft.path)"},"commit":{"sha":"\(sha)"}}
      """
    let stub = Stub([
      (200, privateRepo), (0, ""), (0, ""), (200, privateRepo), (404, ""), (200, privateRepo),
      (201, receipt),
    ])
    #expect(await stub.client.save(draft, using: account) == .unconfirmed)
    #expect(await stub.client.save(draft, using: account, recheck: true) == .saved(commit: sha))
    let writes = await stub.requests.filter { $0.httpMethod == "PUT" }
    try #require(writes.count == 2)
    #expect(writes[0].url == writes[1].url)
    for request in writes {
      let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
      #expect(body["content"] == draft.bytes.base64EncodedString())
      #expect(body["sha"] == nil)
    }
  }

  @Test func changingDestinationDuringRetryStopsUpload() async throws {
    let draft = try note()
    let stub = Stub([
      (200, privateRepo), (404, ""), (200, privateRepo.replacingOccurrences(of: "47", with: "99")),
    ])
    #expect(
      await stub.client.save(draft, using: account, recheck: true) == .failed(.destinationChanged))
    #expect(await stub.requests.allSatisfy { $0.httpMethod == "GET" })
  }

  @Test func rejectedWritesDoNotLeakServerDetails() async throws {
    let draft = try note()
    let cases: [(Int, CaptureFailure)] = [
      (401, .authentication), (403, .accessDenied), (404, .unavailable), (429, .rateLimited),
      (307, .unsafeDestination),
    ]
    for (status, failure) in cases {
      let stub = Stub([(200, privateRepo), (status, "private content")])
      #expect(await stub.client.save(draft, using: account) == .failed(failure))
      #expect(await stub.requests.count == 2)
    }
  }

  @Test func wrongAccountNeverMakesARequest() async throws {
    let draft = try note()
    let changed = GitHubAccount(
      repository: Repository(id: 55, fullName: repo.fullName, branch: repo.branch), token: "fixture"
    )
    let stub = Stub([])
    #expect(await stub.client.save(draft, using: changed) == .failed(.destinationChanged))
    #expect(await stub.requests.isEmpty)
  }
}

extension InboxTests {
  @Test func limitsEncodedBytesForInlineVerification() throws {
    let single = try InboxNote(capture: Capture(text: "a"), repository: repo)
    let room = 1_000_000 - single.bytes.count
    let text =
      "a" + String(repeating: "é", count: room / 2) + String(repeating: "a", count: room % 2)
    let atLimit = try InboxNote(capture: Capture(text: text), repository: repo)
    #expect(atLimit.bytes.count == 1_000_000)
    #expect(throws: CaptureFailure.tooLarge) {
      try InboxNote(capture: Capture(text: text + "b"), repository: repo)
    }
  }
}
