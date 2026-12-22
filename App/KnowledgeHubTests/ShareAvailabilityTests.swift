import Foundation
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import KnowledgeHub
@testable import KnowledgeHubCore

private let repo = Repository(id: 1, fullName: "example/notes", branch: "main")

private actor ShareAccount: AccountStore {
  var result: Result<GitHubAccount?, CaptureFailure> = .success(nil)
  private var cancelOnRead = false
  func cancelNextRead() { cancelOnRead = true }
  func read() async throws -> GitHubAccount? {
    if cancelOnRead {
      cancelOnRead = false
      // The host dismisses the extension while it awaits a successful Keychain read.
      await Task.yield()
      withUnsafeCurrentTask { $0?.cancel() }
    }
    return try result.get()
  }
  func lock() { result = .failure(.keychain) }
  func store(_ account: GitHubAccount, ifCurrent: @Sendable () throws -> Void = {}) throws {
    try ifCurrent()
    result = .success(account)
  }
  func remove() { result = .success(nil) }
}

@MainActor
struct ShareAvailabilityTests {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  private let account = ShareAccount()
  var queue: CaptureQueue { CaptureQueue(directory: directory) }

  @Test func disconnectedShareKeepsLinkPreviewAndSkipsHistory() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try queue.enqueue(InboxNote(capture: Capture(text: "Example"), repository: repo))
    let source = try #require(URL(string: "https://example.org/preview"))
    let link = NSItemProvider(object: source as NSURL)
    let preview = NSItemProvider(item: Data() as NSData, typeIdentifier: "public.png")
    let service = InboxService(keychain: account, queue: queue, fromExtension: true)
    let draft = try await ShareInput.sharedCapture([link, preview], service: service)
    let editor = CaptureEditor(draft: draft, service: service)
    await editor.refresh()
    #expect(editor.needsSetup)
    #expect(editor.draft.sourceURL == source)
    #expect(!editor.hasHistory)
    #expect(await service.snapshotCount == 0)
    let app = CaptureEditor(service: InboxService(keychain: account, queue: queue))
    await app.refresh()
    #expect(app.hasHistory)
    #expect(await app.service.snapshotCount == 1)
  }

  @Test func onlyLoadFileAfterUnlockAndConnection() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appending(path: "report.bin")
    try Data(count: 10_000_000).write(to: file)
    let loads = Mutex(0)
    let provider = NSItemProvider()
    provider.registerFileRepresentation(
      forTypeIdentifier: UTType.data.identifier, fileOptions: [], visibility: .all
    ) { done in
      loads.withLock { $0 += 1 }
      done(file, false, nil)
      return nil
    }
    let service = InboxService(keychain: account, queue: queue, fromExtension: true)
    func load() async throws -> Capture {
      try await ShareInput.sharedCapture([provider], service: service)
    }
    await #expect(throws: CaptureFailure.unconfigured) { _ = try await load() }
    await account.lock()
    await #expect(throws: CaptureFailure.keychain) { _ = try await load() }
    #expect(loads.withLock { $0 } == 0)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["report.bin"])
    try await account.store(GitHubAccount(repository: repo, token: "fixture"))
    await account.cancelNextRead()
    let dismissed = Task { @MainActor in try await load() }
    await #expect(throws: CancellationError.self) { _ = try await dismissed.value }
    #expect(loads.withLock { $0 } == 0)
    #expect(await service.snapshotCount == 0)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["report.bin"])
    let draft = try await load()
    #expect(draft.attachment?.info.size == 10_000_000)
    #expect(loads.withLock { $0 } == 1)
  }
}
