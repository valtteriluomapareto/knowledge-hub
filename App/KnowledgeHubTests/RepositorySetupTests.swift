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

extension RepositorySetupTests {
  @MainActor @Test func failedRecheckReplacesVerifiedStatus() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let service = InboxService(keychain: store, client: GitHubClient { reply($0) })
    let setup = RepositorySetup(repository: repo, service: service)
    await setup.checkConnection()
    #expect(setup.verified == repo)
    try await store.remove()
    await setup.checkConnection()
    #expect(setup.verified == nil)
    #expect(setup.error != nil)
    #expect(setup.repository == repo)
  }

  @Test func connectionCheckIsReadOnlyAndRejectsLateSuccess() async throws {
    let store = AccountKeychain(service: "test-\(UUID())")
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let client = GitHubClient { request in
      #expect(request.httpMethod == "GET")
      #expect(request.url?.path == "/repos/ava/notes")
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client)
    #expect(try await service.checkConnection(repo) == repo)
    #expect(try await store.read()?.token == "fixture")
    let delayed = InboxService(
      keychain: store,
      client: GitHubClient { request in
        try await store.remove()
        return reply(request)
      })
    await #expect(throws: CaptureFailure.destinationChanged) {
      try await delayed.checkConnection(repo)
    }
    #expect(try await store.read() == nil)
  }

  @MainActor @Test func historyRetryReconcilesOpenEditorBeforeClear() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let queue = CaptureQueue(directory: folder)
    let session = SaveSession { note, _ in
      do { try queue.enqueue(note) } catch { return .failed(.storage) }
      return .queued
    }
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    await session.save(Capture(text: "note"), to: repo)
    let note = try #require(session.note)
    let claim = try #require(try queue.claim(note.id, now: Date()))
    _ = try queue.finish(claim, outcome: .unconfirmed)
    let store = AccountKeychain(service: "test-\(UUID())")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let service = InboxService(
      keychain: store,
      client: GitHubClient { request in
        #expect(request.httpMethod == "GET")
        if request.url?.path == "/repos/ava/notes" { return reply(request) }
        let file = """
          {"type":"file","encoding":"base64","path":"\(note.path)","content":"\(note.bytes.base64EncodedString())"}
          """
        return .init(status: 200, data: Data(file.utf8))
      }, queue: queue)
    let history = CaptureHistory(service: service)
    await history.reload(session)
    #expect(history.items.first?.state == .unconfirmed)
    let sibling = folder.appending(path: UUID().uuidString + ".plist")
    try Data().write(to: sibling)
    await history.retry(note.id, session: session)
    #expect(history.failed)
    let confirmed = try #require(history.announcement)
    #expect(confirmed.text == "Saved to GitHub")
    await history.reload(session)
    #expect(history.announcement == confirmed)
    #expect(history.items.first?.state == .saved)
    try FileManager.default.removeItem(at: sibling)
    await history.clear(history.savedIDs, session: session)
    #expect(history.items.isEmpty)
    #expect(session.state == .finished(.saved(commit: nil)))
    await session.retry()
    #expect(try queue.entries().isEmpty)
    try await store.remove()
  }
}

extension RepositorySetupTests {
  @MainActor @Test(arguments: [true, false])
  func manualRetryJoinsAutomaticUpload(activateWhileBusy: Bool) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let queue = CaptureQueue(directory: folder)
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    let store = AccountKeychain(service: "test-\(UUID())")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"))
    let note = try InboxNote(capture: Capture(text: "same"), repository: repo)
    try queue.enqueue(note)
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (events, release) = AsyncStream<Void>.makeStream()
    actor Writes {
      var paths: [String] = []
      func add(_ path: String) { paths.append(path) }
    }
    let writes = Writes()
    let client = GitHubClient { request in
      guard request.httpMethod == "PUT" else { return reply(request) }
      await writes.add(request.url?.path ?? "")
      signal.yield()
      for await _ in events { break }
      let file = """
        {"content":{"path":"\(note.path)"},"commit":{"sha":"\(String(repeating:"a",count:40))"}}
        """
      return .init(status: 201, data: Data(file.utf8))
    }
    let service = InboxService(keychain: store, client: client, queue: queue)
    let history = CaptureHistory(service: service)
    let session = SaveSession { _, _ in .unconfirmed }
    let editor = CaptureEditor(service: service)
    let recovery = Task { await editor.resumeUploads(onActivation: true) }
    for await _ in started { break }
    #expect(editor.uploads.title == "Uploading 1 capture")
    // A second process can queue another capture while the first PUT is suspended.
    let other = try InboxNote(capture: Capture(text: "another"), repository: repo)
    try CaptureQueue(directory: folder).enqueue(other)
    await editor.resumeUploads(onActivation: false)
    #expect(editor.uploads.title == "Uploading 1 capture")
    #expect(editor.uploads.detail == "Keep your iPhone unlocked.  1 waiting")
    let claimed = try #require(try queue.claim(other.id, now: Date()))
    #expect(try queue.finish(claimed, outcome: .failed(.authentication)))
    await editor.resumeUploads(onActivation: activateWhileBusy)
    #expect(editor.uploads.title == "1 capture needs attention")
    #expect(editor.uploads.detail == "1 uploading")
    let retry = Task { await history.retry(note.id, session: session) }
    while !history.retrying.contains(note.id) { await Task.yield() }
    release.finish()
    await recovery.value
    #expect(editor.uploads.title == "1 capture needs attention")
    await retry.value
    #expect(await writes.paths == ["/repos/ava/notes/contents/" + note.path])
    #expect(history.items.first { $0.id == note.id }?.state == .saved)
    #expect(history.items.first { $0.id == other.id }?.state == .paused)
    try await store.remove()
    await editor.resumeUploads(onActivation: false)
    #expect(
      try queue.entry(other.id).reason == (activateWhileBusy ? .unconfigured : .authentication))
    #expect(try queue.entry(other.id).attempts == (activateWhileBusy ? 2 : 1))
    await editor.resumeUploads(onActivation: false)
    #expect(try queue.entry(other.id).attempts == (activateWhileBusy ? 2 : 1))
  }
}

private actor SetupStore: AccountStore {
  private(set) var writes = 0
  private(set) var requests = 0
  private var account: GitHubAccount?
  private let beforeWrite: @Sendable () async -> Void

  init(beforeWrite: @escaping @Sendable () async -> Void = {}) {
    self.beforeWrite = beforeWrite
  }

  func recordRequest() { requests += 1 }
  func read() -> GitHubAccount? { account }
  func store(_ account: GitHubAccount, ifCurrent: @Sendable () throws -> Void) async throws {
    await beforeWrite()
    try ifCurrent()
    writes += 1
    self.account = account
  }
  func remove() { account = nil }
}

extension RepositorySetupTests {
  enum Exit: CaseIterable { case back, replacement, dismissal }

  @MainActor @Test(arguments: Exit.allCases)
  func completedLookupCannotBeReusedAfterLeaving(exit: Exit) async throws {
    let store = SetupStore()
    let client = GitHubClient { request in
      await store.recordRequest()
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client, queue: nil)
    let setup = RepositorySetup(repository: nil, service: service)
    setup.token = "fixture"
    await setup.discover()
    let old = try #require(setup.choices)
    let repo = try #require(setup.selection)
    switch exit {
    case .back: setup.back()
    case .replacement: setup.token = "replacement"
    case .dismissal: setup.dismiss()
    }
    await #expect(throws: CancellationError.self) {
      try await service.connect(repo, from: old)
    }
    #expect(await store.requests == 1)
    #expect(await store.writes == 0)
    #expect(setup.choices == nil)
    #expect(setup.page == .token)
    if exit != .replacement { #expect(setup.token.isEmpty) }
  }

  @MainActor @Test func failedConfirmationEndsAttempt() async throws {
    let store = SetupStore()
    let client = GitHubClient { request in
      await store.recordRequest()
      if request.url?.path == "/user/repos" { return reply(request) }
      return .init(status: 401, data: Data())
    }
    let service = InboxService(keychain: store, client: client, queue: nil)
    let setup = RepositorySetup(repository: nil, service: service)
    setup.token = "fixture"
    await setup.discover()
    let choices = try #require(setup.choices)
    let repo = try #require(setup.selection)
    await setup.connect()
    #expect(setup.error == .authentication)
    #expect(setup.announcement?.text.contains("token") == true)
    #expect(setup.choices == nil)
    #expect(setup.needsToken)
    await setup.discover()
    #expect(setup.page == .token)
    await #expect(throws: CancellationError.self) {
      try await service.connect(repo, from: choices)
    }
    #expect(await store.requests == 2)
    #expect(await store.writes == 0)
  }

  @MainActor @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func backPreventsNextPageAndStaleResults(failure: Bool) async throws {
    let store = SetupStore()
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    let (second, ready) = AsyncStream<Void>.makeStream()
    let (newResponse, finish) = AsyncStream<Void>.makeStream()
    let client = GitHubClient { request in
      await store.recordRequest()
      if await store.requests == 1 {
        signal.yield()
        for await _ in resume { break }
        if failure { return .init(status: 401, data: Data()) }
        return .init(status: 200, data: Data("[]".utf8), hasNext: true)
      }
      if await store.requests == 2 {
        ready.yield()
        for await _ in newResponse { break }
      }
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client, queue: nil)
    let setup = RepositorySetup(repository: nil, service: service)
    setup.token = "first"
    let task = Task { await setup.discover() }
    for await _ in started { break }
    setup.back()
    setup.token = "second"
    let next = Task { await setup.discover() }
    for await _ in second { break }
    release.finish()
    await task.value
    #expect(await store.requests == 2)
    #expect(setup.page == .loading)
    #expect(setup.announcement == nil)
    #expect(setup.error == nil)
    finish.finish()
    await next.value
    #expect(setup.page == .picker)
    #expect(setup.selection != nil)
    #expect(await store.writes == 0)
  }

  @MainActor @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func lateConfirmationCannotStoreOrCancelNewPicker(failure: Bool) async throws {
    let store = SetupStore()
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    let client = GitHubClient { request in
      await store.recordRequest()
      if request.url?.path != "/user/repos",
        request.value(forHTTPHeaderField: "Authorization") == "Bearer first"
      {
        signal.yield()
        for await _ in resume { break }
        if failure { return .init(status: 401, data: Data()) }
      }
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client, queue: nil)
    let previous = RepositorySetup(repository: nil, service: service)
    previous.token = "first"
    await previous.discover()
    let task = Task { await previous.connect() }
    for await _ in started { break }
    let next = RepositorySetup(repository: nil, service: service)
    next.token = "second"
    await next.discover()
    previous.dismiss()
    #expect(previous.committing)
    release.finish()
    await task.value
    #expect(!previous.committing)
    #expect(previous.error == nil)
    #expect(previous.repository == nil)
    #expect(await store.writes == 0)
    #expect(await store.requests == 3)
    await next.connect()
    #expect(next.page == .connected)
    #expect(await store.requests == 4)
    #expect(await store.writes == 1)
    #expect(await store.read()?.token == "second")
  }

  @MainActor @Test(.timeLimit(.minutes(1)))
  func cancellationWhileWaitingForStorePreventsMutation() async throws {
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    let store = SetupStore {
      signal.yield()
      for await _ in resume { break }
    }
    let service = InboxService(
      keychain: store, client: GitHubClient { reply($0) }, queue: nil)
    let setup = RepositorySetup(repository: nil, service: service)
    setup.token = "fixture"
    await setup.discover()
    let task = Task { await setup.connect() }
    for await _ in started { break }
    setup.dismiss()
    #expect(setup.committing)
    release.finish()
    await task.value
    #expect(!setup.committing)
    #expect(await store.writes == 0)
    #expect(setup.repository == nil)
  }
}

extension RepositorySetupTests {
  @MainActor
  @Test(arguments: [
    CaptureFailure.unsafeDestination, .offline, .authentication,
  ])
  func checksReflectCurrentAccess(failure: CaptureFailure) async throws {
    let store = SetupStore()
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"), ifCurrent: {})
    let client = GitHubClient { request in
      await store.recordRequest()
      guard await store.requests == 2 else { return reply(request) }
      switch failure {
      case .offline: throw URLError(.notConnectedToInternet)
      case .authentication: return .init(status: 401, data: Data())
      default:
        let json =
          #"{"id":7,"full_name":"ava/notes","private":false,"visibility":"public","default_branch":"main"}"#
        return .init(status: 200, data: Data(json.utf8))
      }
    }
    let service = InboxService(keychain: store, client: client, queue: nil)
    let setup = RepositorySetup(repository: repo, service: service)
    #expect(setup.verified == nil && setup.error == nil)
    await setup.checkConnection()
    #expect(setup.verified == repo)
    await setup.checkConnection()
    #expect(setup.repository == repo)
    #expect(setup.error == failure)
    #expect(setup.verified == nil)
    await setup.checkConnection()
    #expect(setup.verified == repo)
    #expect(setup.error == nil)
    await setup.discover(useSaved: true)
    #expect(setup.verified == nil)
    setup.back()
    #expect(setup.page == .connected)
    #expect(setup.verified == nil)
  }

  @MainActor @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func lateCheckAfterBackCannotReplaceCurrentResult(oldSuccess: Bool) async throws {
    let store = SetupStore()
    let repo = Repository(id: 7, fullName: "ava/notes", branch: "main")
    try await store.store(GitHubAccount(repository: repo, token: "fixture"), ifCurrent: {})
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (resume, release) = AsyncStream<Void>.makeStream()
    defer { release.finish() }
    let client = GitHubClient { request in
      await store.recordRequest()
      let first = await store.requests == 1
      if first {
        signal.yield()
        for await _ in resume { break }
      }
      return first == oldSuccess ? reply(request) : .init(status: 401, data: Data())
    }
    let service = InboxService(keychain: store, client: client, queue: nil)
    let setup = RepositorySetup(repository: repo, service: service)
    let task = Task { await setup.checkConnection() }
    for await _ in started { break }
    #expect(setup.checking)
    setup.editToken()
    setup.back()
    #expect(!setup.checking)
    await setup.checkConnection()
    let latest = try #require(setup.announcement)
    release.finish()
    await task.value
    #expect(setup.announcement == latest)
    #expect(setup.verified == (oldSuccess ? nil : repo))
    #expect(setup.error == (oldSuccess ? .authentication : nil))
  }
}

extension RepositorySetupTests {
  @MainActor @Test func announcesSetupAndRepeatedChecksWithoutBackgroundUpdates() async throws {
    let store = SetupStore()
    let client = GitHubClient { request in
      await store.recordRequest()
      if await store.requests == 1 { return .init(status: 200, data: Data("[]".utf8)) }
      if await store.requests >= 6 { return .init(status: 401, data: Data()) }
      return reply(request)
    }
    let service = InboxService(keychain: store, client: client, queue: nil)
    let setup = RepositorySetup(repository: nil, service: service)
    setup.token = "fixture"
    await setup.discover()
    #expect(setup.announcement?.text == "No repositories found")
    await setup.discover()
    #expect(setup.announcement?.text == "Choose repository")
    await setup.connect()
    #expect(setup.announcement?.text == "Destination saved")
    await setup.checkConnection()
    let checked = try #require(setup.announcement)
    #expect(checked.text.contains("Write access"))
    await setup.refreshPending()
    #expect(setup.announcement == checked)
    await setup.checkConnection()
    #expect(setup.announcement?.text == checked.text)
    #expect(setup.announcement != checked)
    await setup.checkConnection()
    #expect(setup.announcement?.text.contains("token") == true)
  }
}

extension RepositorySetupTests {
  @MainActor @Test func historyRetryCannotAnnounceCachedItemAfterFailedReload() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let queue = CaptureQueue(directory: folder)
    let session = SaveSession { _, _ in .queued }
    let note = try InboxNote(capture: Capture(text: "example"), repository: original.repository)
    try queue.enqueue(note)
    let service = InboxService(
      keychain: SetupStore(), client: GitHubClient { reply($0) }, queue: queue)
    let history = CaptureHistory(service: service)
    await history.reload(session)
    #expect(history.items.first?.state == .queued)
    try FileManager.default.removeItem(at: folder)
    try Data().write(to: folder)
    await history.retry(note.id, session: session)
    #expect(history.failed)
    #expect(history.announcement?.text == "Couldn’t update history")
  }
}
