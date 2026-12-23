import Foundation
import Testing
@testable import KnowledgeHubCore

private let original = Repository(id: 12, fullName: "robin/notes", branch: "main")

/// Stores files by branch and answers any former repository name with a redirect.
private actor MovedServer {
  var live = original
  var branches: [String: [String: Data]] = ["main": [:]]
  var writes: [String] = []
  var loseNoteReply = false
  var outage = false
  var accessible = true

  func rename(to repository: Repository, keepingBranch: Bool = false) {
    live = repository
    guard branches[repository.branch] == nil else { return }
    branches[repository.branch] = keepingBranch ? [:] : branches.removeValue(forKey: "main")
  }
  func loseNextNote() { loseNoteReply = true }
  func setOutage(_ value: Bool) { outage = value }
  func setAccess(_ value: Bool) { accessible = value }
  func replace(_ path: String, on branch: String, with data: Data?) {
    branches[branch]?[path] = data
  }

  func respond(_ request: URLRequest) throws -> GitHubClient.Response {
    let url = try #require(request.url)
    guard accessible else { return .init(status: 404, data: Data()) }
    let root = "/repos/" + live.fullName
    guard url.path == root || url.path.hasPrefix(root + "/") else {
      return .init(status: 301, data: Data())
    }
    if url.path == root {
      let body =
        #"{"id":\#(live.id),"full_name":"\#(live.fullName)","private":true,"visibility":"private","default_branch":"\#(live.branch)"}"#
      return .init(status: 200, data: Data(body.utf8))
    }
    if outage { return .init(status: 503, data: Data()) }
    let path = String(url.path.dropFirst((root + "/contents/").count))
    if request.httpMethod == "PUT" {
      let fields = try JSONDecoder().decode(
        [String: String].self, from: #require(request.httpBody))
      let branch = try #require(fields["branch"])
      guard branches[branch]?[path] == nil else { return .init(status: 422, data: Data()) }
      branches[branch]?[path] = Data(base64Encoded: try #require(fields["content"]))
      writes.append(branch + ":" + path)
      if loseNoteReply, path.hasSuffix(".md") {
        loseNoteReply = false
        outage = true
        throw URLError(.timedOut)
      }
      let sha = String(repeating: "a", count: 40)
      let receipt = #"{"content":{"path":"\#(path)"},"commit":{"sha":"\#(sha)"}}"#
      return .init(status: 201, data: Data(receipt.utf8))
    }
    let ref = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
    guard let bytes = branches[ref ?? ""]?[path] else { return .init(status: 404, data: Data()) }
    if path.hasPrefix("inbox/assets/") { return .init(status: 200, data: bytes) }
    let file =
      #"{"path":"\#(path)","type":"file","encoding":"base64","content":"\#(bytes.base64EncodedString())"}"#
    return .init(status: 200, data: Data(file.utf8))
  }

  nonisolated var client: GitHubClient { GitHubClient { try await self.respond($0) } }
}

struct MovedRepositoryTests {
  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  var queue: CaptureQueue { CaptureQueue(directory: folder) }
  private let server = MovedServer()

  private func enqueue(attachment: Bool = false) throws -> InboxNote {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "input.csv")
    try Data("a,b".utf8).write(to: file)
    let note = try InboxNote(
      capture: Capture(
        text: "Example", attachment: attachment ? try queue.stage(file, as: .file) : nil),
      repository: original)
    try queue.enqueue(note)
    return note
  }

  private func deliver(
    _ note: InboxNote, as repository: Repository, trigger: CaptureQueue.Trigger = .manual
  ) async -> SaveOutcome {
    await queue.deliver(note.id, client: server.client, trigger: trigger) {
      GitHubAccount(repository: repository, token: "fixture")
    }
  }

  @Test(arguments: [
    Repository(id: 12, fullName: "robin/uplink-notes", branch: "main"),
    Repository(id: 12, fullName: "robin/notes", branch: "trunk"),
    Repository(id: 12, fullName: "sam/archive", branch: "trunk"),
  ])
  func pendingCaptureFollowsReconnectedRepository(moved: Repository) async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let note = try enqueue(attachment: true)
    await server.rename(to: moved)
    #expect(await deliver(note, as: original) == .failed(.destinationChanged))
    #expect(try queue.entry(note.id).repository == original)

    guard case .saved = await deliver(note, as: moved, trigger: .activation) else {
      Issue.record("Expected delivery to the reconnected repository")
      return
    }
    let attachment = "inbox/assets/\(note.id.uuidString.lowercased()).csv"
    #expect(await server.writes == [attachment, note.path].map { moved.branch + ":" + $0 })
    #expect(await server.branches[moved.branch]?[note.path] == note.bytes)
    #expect(try queue.entry(note.id).repository == moved)
  }

  enum OldBranch: CaseIterable { case matching, different, renamed, unreadable }

  @Test(arguments: OldBranch.allCases)
  func possibleWriteIsCheckedOnItsOriginalBranch(state: OldBranch) async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let note = try enqueue()
    await server.loseNextNote()
    #expect(await deliver(note, as: original) == .unconfirmed)
    let moved = Repository(id: 12, fullName: "robin/uplink-notes", branch: "trunk")
    let previous = Repository(id: 12, fullName: moved.fullName, branch: "main")
    await server.rename(to: moved, keepingBranch: state != .renamed)
    if state == .different {
      await server.replace(note.path, on: "main", with: Data("other".utf8))
    }
    if state != .unreadable { await server.setOutage(false) }

    let outcome = await deliver(note, as: moved)
    let entry = try queue.entry(note.id)
    #expect(await server.writes == ["main:" + note.path])
    switch state {
    case .matching:
      #expect(outcome == .saved(commit: nil))
      #expect(entry.repository == previous)
    case .different:
      #expect(outcome == .conflict)
      #expect(entry.repository == previous)
    case .renamed:
      #expect(outcome == .saved(commit: nil))
      #expect(entry.repository == moved)
    case .unreadable:
      #expect(outcome == .unconfirmed)
      #expect(entry.reason == .unavailable)
      #expect(entry.uncertain)
      #expect(entry.repository == previous)
    }
  }

  enum OldFile: CaseIterable { case intact, replaced, removed }

  @Test(arguments: OldFile.allCases)
  func originalBranchMustStillHoldTheAttachment(state: OldFile) async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let note = try enqueue(attachment: true)
    let attachment = "inbox/assets/\(note.id.uuidString.lowercased()).csv"
    await server.loseNextNote()
    #expect(await deliver(note, as: original) == .unconfirmed)
    let moved = Repository(id: 12, fullName: original.fullName, branch: "trunk")
    await server.rename(to: moved, keepingBranch: true)
    await server.setOutage(false)
    if state != .intact {
      await server.replace(attachment, on: "main", with: state == .removed ? nil : Data("x".utf8))
    }
    let outcome = await deliver(note, as: moved)
    #expect(outcome == (state == .intact ? .saved(commit: nil) : .conflict))
    #expect(
      FileManager.default.fileExists(atPath: queue.payload(note.id).path) == (state != .intact))
    #expect(await server.writes == [attachment, note.path].map { "main:" + $0 })
  }

  @Test func olderAttemptedRecordChecksItsOriginalBranch() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let note = try enqueue()
    var legacy = try queue.read(note.id)
    legacy.remotePossible = nil
    legacy.attempts = 1
    try queue.write(legacy)
    await server.replace(note.path, on: "main", with: note.bytes)
    let moved = Repository(id: 12, fullName: original.fullName, branch: "trunk")
    await server.rename(to: moved, keepingBranch: true)
    #expect(await deliver(note, as: moved) == .saved(commit: nil))
    #expect(await server.writes.isEmpty)
    #expect(try queue.entry(note.id).repository == original)
  }

  @Test func lostAccessIsNotProofThatTheNoteIsMissing() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let note = try enqueue()
    await server.loseNextNote()
    #expect(await deliver(note, as: original) == .unconfirmed)
    let moved = Repository(id: 12, fullName: original.fullName, branch: "trunk")
    await server.rename(to: moved, keepingBranch: true)
    await server.setOutage(false)
    await server.setAccess(false)
    #expect(await deliver(note, as: moved) == .unconfirmed)
    let entry = try queue.entry(note.id)
    #expect(entry.reason == .repositoryNotFound)
    #expect(entry.repository == original)
    await server.setAccess(true)
    #expect(await deliver(note, as: moved) == .saved(commit: nil))
    #expect(await server.writes == ["main:" + note.path])
  }
}
