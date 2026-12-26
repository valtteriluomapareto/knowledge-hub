import Foundation
import Testing
@testable import KnowledgeHub
@testable import KnowledgeHubCore

private let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")

private actor UploadFixture: AccountStore {
  private var account: GitHubAccount? = GitHubAccount(repository: repo, token: "fixture")
  let started = AsyncStream<Void>.makeStream()
  let release = AsyncStream<Void>.makeStream()
  let bytes = Data(count: 1_000_001)
  private var assets: Set<String> = []
  private(set) var assetWrites = 0
  private(set) var noteWrites = 0
  private(set) var cancelled = false

  func read() -> GitHubAccount? { account }
  func remove() { account = nil }
  func store(_ account: GitHubAccount, ifCurrent: @Sendable () throws -> Void) throws {
    try ifCurrent()
    self.account = account
  }

  func respond(_ request: URLRequest) async throws -> GitHubClient.Response {
    let path = request.url?.path ?? ""
    let write = request.httpMethod == "PUT"
    if path.contains("/inbox/assets/") {
      if !write {
        return !assets.contains(path)
          ? .init(status: 404, data: Data()) : .init(status: 200, data: bytes)
      }
      assetWrites += 1
      assets.insert(path)
      started.continuation.yield()
      for await _ in release.stream { break }
      cancelled = Task.isCancelled
      try Task.checkCancellation()
      return .init(status: 201, data: Data())
    }
    if write {
      noteWrites += 1
      let filename = path.components(separatedBy: "/contents/").last ?? ""
      let receipt = """
        {"content":{"path":"\(filename)"},"commit":{"sha":"\(String(repeating: "a", count: 40))"}}
        """
      return .init(status: 201, data: Data(receipt.utf8))
    }
    if path.hasSuffix(".md") { return .init(status: 404, data: Data()) }
    let metadata =
      #"{"id":7,"full_name":"ava/notes","private":true,"visibility":"private","default_branch":"main"}"#
    let second =
      #"{"id":8,"full_name":"ava/other","private":true,"visibility":"private","default_branch":"main"}"#
    let response =
      switch path {
      case "/user/repos": "[\(metadata),\(second)]"
      case "/repos/ava/other": second
      default: metadata
      }
    return .init(status: 200, data: Data(response.utf8))
  }
}

struct UploadLifetimeTests {
  enum Action: CaseIterable {
    case activation, periodic, directSave, disconnect, replaceToken, changeRepository
  }

  @Test(.timeLimit(.minutes(1)), arguments: Action.allCases)
  func suspendedAttachment(action: Action) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let queue = CaptureQueue(directory: folder)
    let fixture = UploadFixture()
    defer { fixture.release.continuation.finish() }
    let file = folder.appending(path: "synthetic.csv")
    try fixture.bytes.write(to: file)
    let note = try InboxNote(
      capture: Capture(attachment: try queue.stage(file, as: .file)), repository: repo,
      created: Date(timeIntervalSince1970: 1))
    let next = try InboxNote(capture: Capture(text: "next"), repository: repo)
    let service = InboxService(
      keychain: fixture, client: GitHubClient { try await fixture.respond($0) }, queue: queue)
    if action != .directSave { try queue.enqueue(note) }
    if action == .activation { try queue.enqueue(next) }
    let owner = Task {
      if action == .directSave {
        _ = await service.submit(note, recheck: false)
      } else {
        await service.resume(onActivation: action != .periodic)
      }
    }
    for await _ in fixture.started.stream { break }
    switch action {
    case .activation, .periodic:
      owner.cancel()
      if action == .periodic {
        // A paused arrival needs the activation that occurs while the PUT is busy.
        try queue.enqueue(next)
        let claim = try #require(try queue.claim(next.id, now: Date()))
        #expect(try queue.finish(claim, outcome: .failed(.authentication)))
      }
      await service.resume(onActivation: true)
      let waiter = Task { await service.deliver(note.id) }
      waiter.cancel()
      fixture.release.continuation.finish()
      _ = await waiter.value
    case .directSave: owner.cancel()
    case .disconnect: try await service.disconnect()
    case .replaceToken, .changeRepository:
      let choices = try await service.discover(token: action == .replaceToken ? "replacement" : nil)
      let selected =
        action == .replaceToken ? repo : Repository(id: 8, fullName: "ava/other", branch: "main")
      _ = try await service.connect(selected, from: choices)
    }
    fixture.release.continuation.finish()
    await owner.value
    #expect(await fixture.assetWrites == 1)
    if action == .activation || action == .periodic {
      #expect(await !fixture.cancelled)
      #expect(await fixture.noteWrites == 1)
      #expect(try queue.entry(note.id).state == .saved)
      #expect(try queue.entry(next.id).attempts == (action == .periodic ? 1 : 0))
      await service.resume(onActivation: false)
      #expect(try queue.entry(next.id).state == .saved)
      #expect(await fixture.noteWrites == 2)
      #expect(await fixture.assetWrites == 1)
    } else {
      #expect(await fixture.cancelled)
      #expect(await fixture.noteWrites == 0)
      #expect(try queue.entry(note.id).state == .unconfirmed)
      if action == .disconnect {
        let choices = try await service.discover(token: "restored")
        _ = try await service.connect(repo, from: choices)
        _ = await service.deliver(note.id)
        #expect(try queue.entry(note.id).state == .saved)
        #expect(await fixture.assetWrites == 1)
        #expect(await fixture.noteWrites == 1)
      }
    }
  }
}

extension UploadLifetimeTests {
  @Test(.timeLimit(.minutes(1)), arguments: [false, true])
  func batchOverlapsTwoFilesAndJoinsOnResume(throughShare: Bool) async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let queue = CaptureQueue(directory: dir)
    let fixture = UploadFixture()
    defer { fixture.release.continuation.finish() }
    let file = dir.appending(path: "synthetic.csv")
    try fixture.bytes.write(to: file)
    let files = try (0..<3).map { _ in try queue.stage(file, as: .file) }
    let service = InboxService(
      keychain: fixture, client: GitHubClient { try await fixture.respond($0) }, queue: queue)
    let origin = throughShare ? InboxService(queue: queue, fromExtension: true) : service
    let result = await origin.enqueueFiles(Capture(attachments: files), to: repo)
    #expect(result.ids.count == 3)
    let scheduler = Task { await service.resume(onActivation: true) }
    var events = fixture.started.stream.makeAsyncIterator()
    _ = await events.next()
    _ = await events.next()
    #expect(await fixture.assetWrites == 2)
    #expect(try queue.entries().count { $0.state == .uploading } == 2)
    scheduler.cancel()
    if !throughShare {
      let waiting = try #require(try queue.entries().first { $0.state == .queued })
      #expect(try await service.discard(waiting) == .removed)
    }
    fixture.release.continuation.finish()
    await scheduler.value
    if !throughShare {
      // Both remaining records have already dispatched their PUTs.
      for entry in try queue.entries() { _ = await service.deliver(entry.id, trigger: .scheduled) }
    }
    let entries = try queue.entries()
    #expect(entries.count == (throughShare ? 3 : 2))
    #expect(entries.allSatisfy { $0.state == .saved })
    #expect(await fixture.assetWrites == entries.count)
    #expect(await fixture.noteWrites == entries.count)
  }
}

extension UploadLifetimeTests {
  @Test func activityTracksVerifiedResultsAndIgnoresLateCallbacks() {
    var progress = UploadProgress()
    let first = UUID()
    let second = UUID()
    progress.begin(first)
    progress.begin(second)
    progress.update(first, percent: 100)
    progress.update(first, percent: 10)
    #expect(progress.completed == 99)
    progress.finish(first, outcome: .saved(commit: nil))
    progress.update(first, percent: 75)
    progress.finish(first, outcome: .unconfirmed)
    #expect(progress.completed == 100)
    #expect(!progress.finished)
    progress.update(second, percent: 90)
    progress.finish(second, outcome: .conflict)
    #expect(progress.completed == 190)
    #expect(progress.finished)
    #expect(progress.saved == 1)
    #expect(progress.interrupted == 1)
    #expect(progress.total == 2)
    #expect(progress.subtitle.contains("Check History"))
    progress.begin(second)
    #expect(progress.completed == 190)
    progress.finish(second, outcome: .saved(commit: nil))
    #expect(progress.completed == 200)
    #expect(progress.total == 2)
    #expect(progress.saved == 2)
  }
}
