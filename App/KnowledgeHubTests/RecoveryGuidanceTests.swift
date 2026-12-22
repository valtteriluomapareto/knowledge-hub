import Foundation
import Testing
@testable import KnowledgeHub
@testable import KnowledgeHubCore

private let repo = Repository(id: 1, fullName: "example/notes", branch: "inbox-branch")
private let other = Repository(id: 2, fullName: "example/other", branch: "main")

private actor RecoveryAccount: AccountStore {
  var account = GitHubAccount(repository: repo, token: "fixture")
  func read() -> GitHubAccount? { account }
  func store(_ account: GitHubAccount, ifCurrent: @Sendable () throws -> Void) throws {
    try ifCurrent()
    self.account = account
  }
  func remove() { Issue.record("Unexpected disconnect") }
}

@MainActor
struct RecoveryGuidanceTests {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  var queue: CaptureQueue { CaptureQueue(directory: directory) }

  @Test(arguments: [401, 403, 404, 429, 503], [false, true])
  func firstResponseExplainsNextStep(status: Int, sharing: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let service = InboxService(
      keychain: RecoveryAccount(),
      client: GitHubClient { _ in .init(status: status, data: Data()) },
      queue: queue, fromExtension: sharing)
    let editor = CaptureEditor(draft: Capture(text: "Example"), service: service)
    await editor.refresh()
    await editor.save()
    guard case .finished(let result) = editor.session.state else {
      Issue.record("Expected a locally stored capture")
      return
    }
    let guidance = RecoveryGuidance(
      outcome: result, reason: editor.session.lastError, repository: repo, connected: repo,
      sharing: sharing)
    let message = try #require(editor.session.announcement?.text)
    #expect(!message.contains("Example"))
    #expect(!message.contains(repo.fullName))
    #expect(!editor.protectShareDraft)
    #expect(!guidance.detail.contains("online"))
    if sharing { #expect(guidance.action == .finish) }
    switch status {
    case 401, 403:
      #expect(message.contains("Couldn’t save"))
      #expect(guidance.action == (sharing ? .finish : .settings(.updateToken)))
      if sharing { #expect(guidance.detail.contains("Update token")) }
    case 404:
      #expect(guidance.detail.contains("404"))
      #expect(guidance.detail.contains("access"))
      #expect(guidance.action == (sharing ? .finish : .settings(.checkConnection)))
    case 429:
      #expect(message.contains("Queued"))
      #expect(editor.session.lastError == .rateLimited)
      #expect(!guidance.canRetryOffline)
    default:
      #expect(editor.session.lastError == .unavailable)
      #expect(!guidance.detail.contains("404"))
    }
  }

  @Test(arguments: [false, true])
  func actionsFollowDurableReason(sharing: Bool) throws {
    let cases: [(CaptureFailure, RecoveryGuidance.Action)] = [
      (.unconfigured, .settings(.connect)), (.invalidSettings, .settings(.open)),
      (.unsafeDestination, .settings(.checkConnection)),
      (.destinationChanged, .settings(.changeRepository)),
      (.rejected, .settings(.open)), (.uploadStorage, .retry), (.missingAttachment, .checkAndRetry),
      (.keychain, .retry),
    ]
    for (failure, action) in cases {
      let guidance = RecoveryGuidance(
        outcome: .failed(failure), reason: failure, repository: repo, connected: repo,
        sharing: sharing)
      let canRetry = failure == .keychain || failure == .missingAttachment
      #expect(guidance.action == (sharing && !canRetry ? .finish : action))
      if failure == .destinationChanged {
        #expect(guidance.detail.contains(repo.displayName))
        #expect(guidance.detail.contains(repo.branch))
      }
      let uncertain = RecoveryGuidance(
        outcome: .unconfirmed, reason: failure, repository: repo, connected: repo, sharing: sharing)
      #expect(uncertain.action == .checkAndRetry)
      let largeShare = RecoveryGuidance(
        outcome: .unconfirmed, reason: failure, repository: repo, connected: repo, sharing: true,
        queueOnly: true)
      #expect(largeShare.action == .finish)
      #expect(largeShare.detail.contains("History"))
    }
    let offline = RecoveryGuidance(
      outcome: .queued, reason: .offline, repository: repo, connected: repo, sharing: sharing)
    #expect(offline.canRetryOffline == !sharing)
    #expect(offline.detail.contains("online"))
    let deferred = RecoveryGuidance(
      outcome: .queued, reason: nil, repository: repo, connected: repo, sharing: sharing)
    #expect(!deferred.detail.contains("online"))
    #expect(deferred.action == .finish)
  }

  @Test func switchingKeepsOriginalAndReportsUnreadableWork() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let account = RecoveryAccount()
    let client = GitHubClient { request in
      let record =
        #"{"id":2,"full_name":"example/other","private":true,"visibility":"private","default_branch":"main"}"#
      switch request.url?.path {
      case "/user/repos": return .init(status: 200, data: Data("[\(record)]".utf8))
      case "/repos/example/other": return .init(status: 200, data: Data(record.utf8))
      default: return .init(status: 404, data: Data())
      }
    }
    let service = InboxService(keychain: account, client: client, queue: queue)
    let editor = CaptureEditor(draft: Capture(text: "Example"), service: service)
    await editor.refresh()
    await editor.save()
    let note = try #require(editor.session.note)
    try queue.enqueue(InboxNote(capture: Capture(text: "Second"), repository: other))
    try Data().write(to: directory.appending(path: UUID().uuidString + ".plist"))
    let setup = RepositorySetup(repository: repo, service: service)
    await setup.open(.updateToken)
    #expect(setup.page == .token)
    setup.back()
    await setup.open(.changeRepository)
    #expect(setup.pending.count == 2)
    #expect(setup.pending.hasUnreadable)
    #expect(setup.pending.repositories.contains(repo))
    #expect(setup.pending.repositories.contains(other))
    #expect(setup.selection == other)
    await setup.connect()
    await setup.open(.checkConnection)
    #expect(setup.verified == other)
    await editor.refresh()
    #expect(editor.repository == other)
    #expect(editor.destination == repo)
    #expect(editor.session.note?.id == note.id)
    #expect(try queue.read(note.id).repository == repo)
    #expect(editor.session.state == .finished(.queued))
    #expect(editor.session.lastError == .repositoryNotFound)
    let target = try #require(editor.destination)
    let guidance = RecoveryGuidance(
      outcome: .queued, reason: editor.session.lastError, repository: target,
      connected: editor.repository, sharing: false)
    #expect(guidance.action == .settings(.changeRepository))
    #expect(guidance.detail.contains("404"))
    #expect(guidance.detail.contains(repo.displayName))
    #expect(guidance.detail.contains(repo.branch))
    let disconnected = RecoveryGuidance(
      outcome: .queued, reason: editor.session.lastError, repository: target,
      connected: nil, sharing: false)
    #expect(disconnected.action == .settings(.connect))
    #expect(try queue.entry(note.id).reason == .repositoryNotFound)
  }
}
