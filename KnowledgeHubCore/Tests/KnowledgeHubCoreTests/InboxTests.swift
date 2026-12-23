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
      (401, .authentication), (403, .accessDenied), (404, .repositoryNotFound), (429, .rateLimited),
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

struct QueueTests {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  var queue: CaptureQueue { CaptureQueue(directory: directory) }

  @Test func scanKeepsHealthyEntriesWhenAnotherRecordBreaks() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let bad = directory.appending(path: UUID().uuidString + ".plist")
    try Data().write(to: bad)
    let snapshot = try queue.snapshot()
    #expect(snapshot.hasUnreadable)
    #expect(snapshot.entries.map(\.id) == [draft.id])
    #expect(snapshot.entries.first?.bytes == nil)
    #expect(try queue.entry(draft.id).bytes == nil)
    #expect(try queue.read(draft.id).bytes == draft.bytes)
    try FileManager.default.removeItem(at: bad)
    #expect(try !queue.snapshot().hasUnreadable)
  }

  @Test func offlineRestartRecoversExactDocumentAndKeepsOnlyReceipt() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    let stub = Stub([
      (0, ""), (200, privateRepo), (404, ""), (200, privateRepo),
      (
        201,
        """
        {"content":{"path":"\(draft.path)"},"commit":{"sha":"\(sha)"}}
        """
      ),
    ])
    try queue.enqueue(draft)
    let offline = await queue.deliver(draft.id, client: stub.client) { account }
    #expect(offline == .queued)
    let entry = try #require(try queue.entries().first)
    #expect(entry.state == .queued)
    #expect(entry.created == draft.created)
    #expect(entry.nextAttempt != nil)
    #expect(!entry.isDue(at: .distantPast))
    #expect(entry.isDue(at: .distantFuture))
    let result = await queue.deliver(entry.id, client: stub.client) { account }
    #expect(result == .saved(commit: sha))
    let receipt = try #require(try queue.entries().first)
    #expect(receipt.state == .saved)
    #expect(receipt.path == draft.path)
    #expect(receipt.bytes == nil)
    let requests = await stub.requests
    #expect(requests.map(\.httpMethod) == ["GET", "GET", "GET", "GET", "PUT"])
    let body = try #require(requests.last?.httpBody)
    let fields = try JSONDecoder().decode([String: String].self, from: body)
    #expect(fields["content"] == draft.bytes.base64EncodedString())
    #expect(fields["sha"] == nil)
  }

  @Test func interruptedOwnerCannotRegressReceipt() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let start = Date(timeIntervalSince1970: 42)
    let old = try #require(try queue.claim(draft.id, now: start))
    #expect(try queue.claim(draft.id, now: start) == nil)
    let stub = Stub([(200, privateRepo), (200, readback(draft))])
    let result = await queue.deliver(draft.id, client: stub.client) { account }
    #expect(result == .saved(commit: nil))
    #expect(try !queue.finish(old, outcome: .unconfirmed))
    #expect(try queue.entries().first?.state == .saved)
    #expect(await stub.requests.count == 2)
  }

  @Test func singleWriterAndDisconnectDuringPreflight() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    let client = GitHubClient { request in
      #expect(request.httpMethod == "GET")
      signal.yield()
      for await _ in resume { break }
      return .init(status: 200, data: Data(privateRepo.utf8))
    }
    actor Credentials {
      var value: GitHubAccount? = account
      func disconnect() { value = nil }
    }
    let credentials = Credentials()
    let first = Task { await queue.deliver(draft.id, client: client) { await credentials.value } }
    for await _ in started { break }
    let other = Stub([])
    _ = await queue.deliver(draft.id, client: other.client) { account }
    #expect(await other.requests.isEmpty)
    await credentials.disconnect()
    release.finish()
    #expect(await first.value == .failed(.unconfigured))
    #expect(try queue.entries().first?.state == .paused)
  }

  @Test func failedLocalCommitDoesNotQueue() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try Data().write(to: directory)
    #expect(throws: (any Error).self) { try queue.enqueue(note()) }
  }
}

extension QueueTests {
  @Test func uncertainWriteStaysUnconfirmedUntilItsOriginalBytesAreFound() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    let stub = Stub([
      (200, privateRepo), (0, ""), (0, ""), (0, ""), (200, privateRepo), (200, readback(draft)),
    ])
    try queue.enqueue(draft)
    #expect(throws: CaptureFailure.storage) { try queue.enqueue(draft) }
    for _ in 0..<2 {
      let result = await queue.deliver(draft.id, client: stub.client) { account }
      #expect(result == .unconfirmed)
      #expect(try queue.read(draft.id).bytes == draft.bytes)
    }
    let recovered = await queue.deliver(draft.id, client: stub.client) { account }
    #expect(recovered == .saved(commit: nil))
    #expect(try queue.read(draft.id).bytes == nil)
    #expect(await stub.requests.filter { $0.httpMethod == "PUT" }.count == 1)
  }

  @Test func lockAndRepositoryChangePauseWithoutSendingContent() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    let stub = Stub([(200, privateRepo), (200, readback(draft, bytes: Data("other".utf8)))])
    try queue.enqueue(draft)
    _ = await queue.deliver(draft.id, client: stub.client) { throw CaptureFailure.keychain }
    #expect(try queue.read(draft.id).state == .paused)
    _ = await queue.deliver(draft.id, client: stub.client) {
      GitHubAccount(
        repository: Repository(id: 99, fullName: "person/books", branch: "main"), token: "fixture")
    }
    #expect(try queue.read(draft.id).reason == .destinationChanged)
    #expect(await stub.requests.isEmpty)
    let conflict = await queue.deliver(draft.id, client: stub.client) { account }
    #expect(conflict == .conflict)
    #expect(try queue.read(draft.id).bytes == draft.bytes)
    #expect(await stub.requests.allSatisfy { $0.httpMethod == "GET" })
  }
}

extension QueueTests {
  @Test func damagedRecordDoesNotStrandOtherNotes() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let damaged = directory.appending(path: UUID().uuidString + ".plist")
    try Data("invalid".utf8).write(to: damaged)
    let stub = Stub([
      (200, privateRepo),
      (
        201,
        """
        {"content":{"path":"\(draft.path)"},"commit":{"sha":"\(sha)"}}
        """
      ),
    ])
    for entry in try queue.entries() {
      _ = await queue.deliver(entry.id, client: stub.client) { account }
    }
    #expect(try queue.read(draft.id).state == .saved)
    #expect(try Data(contentsOf: damaged) == Data("invalid".utf8))
  }

  @Test(arguments: [2, 3]) func ownerReplacedDuringCredentialReadCannotDispatch(read: Int)
    async throws
  {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let stub = Stub([(200, privateRepo)])
    actor Reads {
      var count = 0
      func next() -> Int {
        count += 1
        return count
      }
    }
    let reads = Reads()
    _ = await queue.deliver(draft.id, client: stub.client) {
      if await reads.next() == read {
        let winner = try #require(try queue.claim(draft.id, now: .distantFuture))
        #expect(try queue.finish(winner, outcome: .saved(commit: nil)))
      }
      return account
    }
    #expect(await stub.requests.count == read - 2)
    #expect(try queue.read(draft.id).state == .saved)
  }
}

extension QueueTests {
  @Test func branchRaceQueuesAnotherAttemptOnlyForMissingPath() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    let stub = Stub([
      (200, privateRepo), (409, ""), (404, ""), (200, privateRepo), (404, ""), (200, privateRepo),
      (
        201,
        """
        {"content":{"path":"\(draft.path)"},"commit":{"sha":"\(sha)"}}
        """
      ),
    ])
    try queue.enqueue(draft)
    let raced = await queue.deliver(draft.id, client: stub.client) { account }
    #expect(raced == .queued)
    var entry = try queue.read(draft.id)
    entry.nextAttempt = .distantPast
    try queue.write(entry)
    let resumed = await queue.deliver(draft.id, client: stub.client, trigger: .scheduled) {
      account
    }
    #expect(resumed == .saved(commit: sha))
  }
}

extension QueueTests {
  @Test func clearDuringUploadKeepsAllUnresolvedPayloadsAfterRelaunch() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let states: [SaveOutcome?] = [
      .saved(commit: nil), .queued, .conflict, .failed(.authentication), .failed(.rejected),
      .unconfirmed, nil,
    ]
    var notes: [InboxNote] = []
    for (index, state) in states.enumerated() {
      let draft = try InboxNote(
        capture: Capture(text: "note"), repository: repo,
        created: Date(timeIntervalSince1970: Double(index)))
      notes.append(draft)
      try queue.enqueue(draft)
      let claim = try #require(try queue.claim(draft.id, now: Date()))
      if let state { _ = try queue.finish(claim, outcome: state) }
    }
    let before = try queue.entries()
    #expect(before.map(\.id) == notes.reversed().map(\.id))
    try queue.clearCompleted(ids: before.map(\.id))
    let remaining = try queue.entries()
    #expect(
      remaining.map(\.state) == [.uploading, .unconfirmed, .failed, .paused, .conflicted, .queued])
    for note in notes.dropFirst() {
      #expect(try queue.read(note.id).bytes == note.bytes)
    }
  }
}

extension InboxTests {
  @Test(arguments: [
    "https://someone@example.org", "  HtTP://:demo@example.org/p\n",
    "https://s%40mple:demo@example.org/",
  ])
  func standaloneCredentialsCannotEnterNote(_ link: String) {
    #expect(throws: CaptureFailure.linkCredentials) {
      try InboxNote(capture: Capture(text: link), repository: repo)
    }
  }
}

extension QueueTests {
  @Test(
    arguments: [1, 2, 3, 4],
    [CaptureFailure.unconfigured, .authentication, .destinationChanged, .keychain])
  func authorizationChangesBetweenRetryRequests(after: Int, failure: CaptureFailure) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let offline = Stub([(0, "")])
    _ = await queue.deliver(draft.id, client: offline.client) { account }

    // Metadata → missing note → fresh metadata → lost PUT reply → verification.
    let stub = Stub([
      (200, privateRepo), (404, ""), (200, privateRepo), (0, ""), (200, readback(draft)),
    ])
    _ = await queue.deliver(draft.id, client: stub.client) {
      guard await stub.requests.count >= after else { return account }
      switch failure {
      case .keychain: throw CocoaError(.fileReadNoPermission)
      case .authentication: return GitHubAccount(repository: repo, token: "replacement")
      case .destinationChanged:
        return GitHubAccount(
          repository: Repository(id: 55, fullName: repo.fullName, branch: "other"),
          token: account.token)
      default: return nil
      }
    }
    #expect(await stub.requests.count == after)
    let entry = try queue.read(draft.id)
    #expect(entry.state == .paused)
    #expect(entry.reason == failure)
    #expect(entry.uncertain == (after == 4))
    #expect(entry.bytes == draft.bytes)
    #expect(entry.path == draft.path)
    let recovered = Stub([(200, privateRepo), (200, readback(draft))])
    #expect(
      await queue.deliver(draft.id, client: recovered.client) { account } == .saved(commit: nil))
    #expect(await recovered.requests.map(\.httpMethod) == ["GET", "GET"])
  }

  @Test(arguments: [401, 403, 429], [false, true])
  func noteVerificationKeepsReason(status: Int, afterWrite: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    if !afterWrite {
      _ = await queue.deliver(draft.id, client: Stub([(429, "")]).client) { account }
    }
    let stub = Stub([(200, privateRepo)] + (afterWrite ? [(0, "")] : []) + [(status, "")])
    _ = await queue.deliver(draft.id, client: stub.client) { account }
    let entry = try queue.read(draft.id)
    #expect(
      entry.reason
        == (status == 429 ? .rateLimited : status == 401 ? .authentication : .accessDenied))
    #expect(entry.state == (status == 429 ? (afterWrite ? .unconfirmed : .queued) : .paused))
    #expect(entry.uncertain == afterWrite)
    #expect(entry.bytes == draft.bytes)
    #expect((entry.nextAttempt != nil) == (status == 429))
    #expect(
      await stub.requests.map(\.httpMethod)
        == (afterWrite ? ["GET", "PUT", "GET"] : ["GET", "GET"]))
  }
}

extension QueueTests {
  @Test func staleActivationCannotBypassNewDeadline() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let owner = try #require(try queue.claim(draft.id, now: Date()))
    #expect(try queue.finish(owner, outcome: .failed(.rateLimited)))
    let due = try #require(try queue.read(draft.id).nextAttempt)
    #expect(try queue.claim(draft.id, now: due.addingTimeInterval(-1), trigger: .activation) == nil)
    #expect(try queue.claim(draft.id, now: due, trigger: .activation) != nil)
    #expect(try queue.claim(draft.id, now: due, trigger: .scheduled) == nil)
  }
}

extension QueueTests {
  @Test func discardChecksTheCurrentClaimAndRemovesOnlyUnsentBytes() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let original = directory.appending(path: "fixture.csv")
    try Data("a,b".utf8).write(to: original)
    let capture = Capture(attachment: try queue.stage(original, as: .file))
    let pending = try InboxNote(capture: capture, repository: repo)
    try queue.enqueue(pending)
    let selected = try queue.entry(pending.id)
    #expect(selected.isUnsent)
    let rival = CaptureQueue(directory: directory)
    let claim = try #require(try rival.claim(pending.id, now: Date()))
    #expect(try queue.discard(selected) == .blocked)
    #expect(try rival.finish(claim, outcome: .failed(.offline)))
    #expect(try queue.discard(selected) == .removed)
    #expect(try rival.entries().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: queue.payload(pending.id).path))
    #expect(FileManager.default.fileExists(atPath: original.path))
    let transport = Stub([])
    _ = await rival.deliver(pending.id, client: transport.client) { account }
    #expect(await transport.requests.isEmpty)
  }

  @Test func discardIsBlockedAfterRemoteActivityAndOnAmbiguousRecords() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let pending = try note()
    try queue.enqueue(pending)
    let oldSelection = try queue.entry(pending.id)
    let stub = Stub([(200, privateRepo), (403, "")])
    _ = await queue.deliver(pending.id, client: stub.client) { account }
    #expect(await stub.requests.map(\.httpMethod) == ["GET", "PUT"])
    #expect(try queue.discard(oldSelection) == .blocked)
    let next = try #require(try queue.claim(pending.id, now: Date()))
    #expect(try queue.finish(next, outcome: .failed(.authentication)))
    #expect(try !queue.entry(pending.id).isUnsent)
    var legacy = try queue.read(pending.id)
    legacy.remotePossible = nil
    try queue.write(legacy)
    #expect(try queue.discard(oldSelection) == .blocked)
    for state in [QueueEntry.State.unconfirmed, .conflicted, .uploading, .saved] {
      legacy.state = state
      legacy.remotePossible = false
      try queue.write(legacy)
      #expect(try queue.discard(oldSelection) == .blocked)
    }
    let record = directory.appending(path: pending.id.uuidString + ".plist")
    try Data("broken".utf8).write(to: record)
    #expect(throws: (any Error).self) { try queue.discard(oldSelection) }
    #expect(try Data(contentsOf: record) == Data("broken".utf8))
  }

  @Test func verifiedAttachmentRemainsProtectedAfterAnotherAttempt() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let input = directory.appending(path: "sample.csv")
    try Data("1,2".utf8).write(to: input)
    let pending = try InboxNote(
      capture: Capture(attachment: queue.stage(input, as: .file)), repository: repo)
    try queue.enqueue(pending)
    let selected = try queue.entry(pending.id)
    let first = try #require(try queue.claim(pending.id, now: Date()))
    try queue.renew(first, verified: true)
    #expect(try queue.finish(first, outcome: .failed(.accessDenied)))
    let next = try #require(try queue.claim(pending.id, now: Date()))
    #expect(try queue.finish(next, outcome: .failed(.authentication)))
    #expect(try queue.discard(selected) == .blocked)
    #expect(try queue.read(pending.id).bytes == pending.bytes)
    #expect(FileManager.default.fileExists(atPath: queue.payload(pending.id).path))
  }
}

extension QueueTests {
  @Test func interruptedBlobCleanupCannotRestoreDelivery() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let input = directory.appending(path: "sample.csv")
    try Data("1,2".utf8).write(to: input)
    let pending = try InboxNote(
      capture: Capture(attachment: queue.stage(input, as: .file)), repository: repo)
    try queue.enqueue(pending)
    let selected = try queue.entry(pending.id)
    try FileManager.default.removeItem(at: queue.payload(pending.id))
    try FileManager.default.createDirectory(
      at: queue.payload(pending.id), withIntermediateDirectories: false)
    #expect(try queue.discard(selected) == .cleanupPending)
    #expect(try queue.entries().isEmpty)
    #expect(throws: (any Error).self) { try queue.claim(pending.id, now: Date()) }
  }
}

extension QueueTests {
  @Test func firstDisconnectedClaimOfLegacyCaptureRetainsDiscardOption() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let pending = try note()
    try queue.enqueue(pending)
    var legacy = try queue.read(pending.id)
    legacy.remotePossible = nil
    try queue.write(legacy)
    let transport = Stub([])
    _ = await queue.deliver(pending.id, client: transport.client) { nil }
    let entry = try queue.entry(pending.id)
    #expect(entry.isUnsent)
    #expect(await transport.requests.isEmpty)
    #expect(try queue.discard(entry) == .removed)
  }

  @Test func conflictCheckSurvivesLeaseExpiryAndAccessFailureWithoutAutomaticRequests() async throws
  {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let mismatch = readback(draft, bytes: Data("different".utf8))
    let original = Stub([(200, privateRepo), (409, ""), (200, mismatch)])
    #expect(await queue.deliver(draft.id, client: original.client) { account } == .conflict)
    let interrupted = try #require(try queue.claim(draft.id, now: .distantPast))
    let reopened = CaptureQueue(directory: directory)
    let automatic = Stub([])
    for trigger in [CaptureQueue.Trigger.activation, .scheduled] {
      _ = await reopened.deliver(draft.id, client: automatic.client, trigger: trigger) { account }
    }
    let denied = Stub([(200, privateRepo), (403, "")])
    #expect(await reopened.deliver(draft.id, client: denied.client) { account } == .conflict)
    #expect(try reopened.read(draft.id).reason == .accessDenied)
    #expect(try !queue.finish(interrupted, outcome: .unconfirmed))
    _ = await reopened.deliver(draft.id, client: automatic.client, trigger: .activation) { account }
    #expect(await automatic.requests.isEmpty)
    let blocked = Stub([(200, privateRepo), (200, mismatch)])
    #expect(await reopened.deliver(draft.id, client: blocked.client) { account } == .conflict)
    #expect(await blocked.requests.map(\.httpMethod) == ["GET", "GET"])
    let fixed = Stub([(200, privateRepo), (200, readback(draft))])
    #expect(
      await reopened.deliver(draft.id, client: fixed.client) { account } == .saved(commit: nil))
    #expect(await fixed.requests.map(\.httpMethod) == ["GET", "GET"])
  }

  @Test func competingConflictChecksCreateOnlyOneMissingNote() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let owner = try #require(try queue.claim(draft.id, now: Date()))
    #expect(try queue.finish(owner, outcome: .conflict))
    let rival = CaptureQueue(directory: directory)
    let rivalRequests = Stub([])
    let receipt = """
      {"content":{"path":"\(draft.path)"},"commit":{"sha":"\(sha)"}}
      """
    let repaired = Stub([(200, privateRepo), (404, ""), (200, privateRepo), (201, receipt)])
    let client = GitHubClient { request in
      if request.httpMethod == "PUT" {
        _ = await rival.deliver(draft.id, client: rivalRequests.client) { account }
        let fields = try JSONDecoder().decode(
          [String: String].self, from: #require(request.httpBody))
        #expect(fields["sha"] == nil)
        #expect(fields["content"] == draft.bytes.base64EncodedString())
        #expect(request.url?.path.hasSuffix(draft.path) == true)
      }
      let (status, data) = try await repaired.respond(request)
      return .init(status: status, data: data)
    }
    #expect(await queue.deliver(draft.id, client: client) { account } == .saved(commit: sha))
    #expect(await repaired.requests.map(\.httpMethod) == ["GET", "GET", "GET", "PUT"])
    #expect(await rivalRequests.requests.isEmpty)
  }

  @Test(arguments: [false, true])
  func repositoryNotFoundSurvivesRelaunch(write: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let stub = Stub((write ? [(200, privateRepo)] : []) + [(404, "")])
    #expect(await queue.deliver(draft.id, client: stub.client) { account } == .queued)
    let restored = try CaptureQueue(directory: directory).entry(draft.id)
    #expect(restored.reason == .repositoryNotFound)
    #expect(restored.nextAttempt != nil)
    #expect(restored.repository == repo)
    let outage = Stub([(503, "")])
    #expect(await queue.deliver(draft.id, client: outage.client) { account } == .queued)
    #expect(try queue.entry(draft.id).reason == .unavailable)
  }
}

extension QueueTests {
  enum Stalled: CaseIterable { case refused, rejected, conflicted, unconfirmed }

  @Test(arguments: Stalled.allCases)
  func stalledCaptureCanBeDiscarded(kind: Stalled) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let replies: [(Int, String)] =
      switch kind {
      case .refused: [(403, "")]
      case .rejected: [(422, ""), (404, "")]
      case .conflicted: [(409, ""), (200, readback(draft, bytes: Data("other".utf8)))]
      case .unconfirmed: [(0, ""), (0, "")]
      }
    let stub = Stub([(200, privateRepo)] + replies)
    _ = await queue.deliver(draft.id, client: stub.client) { account }
    #expect(await stub.replies.isEmpty)
    #expect(try queue.discard(queue.entry(draft.id)) == .removed)
    #expect(try queue.entries().isEmpty)
  }

  @Test func activeUploadBlocksAWarnedDiscard() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let first = try #require(try queue.claim(draft.id, now: Date()))
    #expect(try queue.finish(first, outcome: .unconfirmed))
    let selected = try queue.entry(draft.id)
    _ = try #require(try queue.claim(draft.id, now: Date()))
    #expect(try queue.discard(selected) == .blocked)
    #expect(try queue.read(draft.id).bytes == draft.bytes)
  }

  @Test func onlyALiveConflictCheckBlocksDiscard() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let draft = try note()
    try queue.enqueue(draft)
    let first = try #require(try queue.claim(draft.id, now: Date()))
    #expect(try queue.finish(first, outcome: .conflict))
    let crashed = try #require(try queue.claim(draft.id, now: .distantPast))
    let selected = try queue.entry(draft.id)
    _ = try #require(try queue.claim(draft.id, now: Date()))
    #expect(try queue.discard(selected) == .blocked)
    try queue.write(crashed)
    #expect(try queue.discard(selected) == .removed)
    #expect(throws: (any Error).self) { try queue.finish(crashed, outcome: .unconfirmed) }
    #expect(try queue.entries().isEmpty)
  }
}
