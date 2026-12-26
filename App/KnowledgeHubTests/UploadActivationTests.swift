import Foundation
import Testing
@testable import KnowledgeHub
@testable import KnowledgeHubCore

private let repoJSON =
  #"{"id":7,"full_name":"ava/notes","private":true,"visibility":"private","default_branch":"main"}"#

struct UploadActivationTests {
  @Test func onlyActivationCleansOldFilesAndKeepsTheOpenDraft() async throws {
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? manager.removeItem(at: folder) }
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let queue = CaptureQueue(directory: folder)
    let orphan = folder.appending(path: UUID().uuidString + ".upload")
    let bytes = Data("synthetic".utf8)
    try bytes.write(to: orphan)
    let draft = try queue.stage(orphan, as: .file)
    for url in [orphan, draft.url] {
      try manager.setAttributes(
        [.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)],
        ofItemAtPath: url.path)
    }
    let service = InboxService(queue: queue)
    await service.resume(onActivation: false, keeping: [draft])
    #expect(manager.fileExists(atPath: orphan.path))
    await service.resume(onActivation: true, keeping: [draft])
    #expect(!manager.fileExists(atPath: orphan.path))
    #expect(try Data(contentsOf: draft.url) == bytes)
  }

  @Test func activationRespectsBackoffAndRestoresPausedCaptures() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let queue = CaptureQueue(directory: folder)
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    struct Credentials: AccountStore {
      let repository: Repository
      func read() async throws -> GitHubAccount? {
        GitHubAccount(repository: repository, token: "fixture")
      }
      func store(_ account: GitHubAccount, ifCurrent: @Sendable () throws -> Void) async throws {
        Issue.record("Unexpected account write")
      }
      func remove() async throws { Issue.record("Unexpected disconnect") }
    }
    let note = try InboxNote(capture: Capture(text: "synthetic"), repository: repo)
    try queue.enqueue(note)
    actor Requests {
      var count = 0
      func next() -> Int {
        count += 1
        return count
      }
    }
    let requests = Requests()
    let client = GitHubClient { request in
      #expect(request.httpMethod == "GET")
      switch await requests.next() {
      case 1: return .init(status: 429, data: Data())
      case 2, 4: return .init(status: 200, data: Data(repoJSON.utf8))
      case 3: return .init(status: 403, data: Data())
      default:
        let body = """
          {"type":"file","encoding":"base64","path":"\(note.path)","content":"\(note.bytes.base64EncodedString())"}
          """
        return .init(status: 200, data: Data(body.utf8))
      }
    }
    let service = InboxService(
      keychain: Credentials(repository: repo), client: client, queue: queue)
    for _ in 0..<4 { await service.resume(onActivation: true) }
    #expect(await requests.count == 1)
    var entry = try queue.read(note.id)
    #expect(entry.reason == .rateLimited)
    entry.nextAttempt = .distantPast
    try queue.write(entry)
    await service.resume(onActivation: true)
    #expect(await requests.count == 3)
    #expect(try queue.read(note.id).reason == .accessDenied)
    await service.resume(onActivation: false)
    #expect(await requests.count == 3)
    await service.resume(onActivation: true)
    #expect(await requests.count == 5)
    #expect(try queue.read(note.id).state == .saved)
  }
}
