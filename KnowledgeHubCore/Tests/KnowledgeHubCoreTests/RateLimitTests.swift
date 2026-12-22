import Foundation
import Testing
@testable import KnowledgeHubCore

struct RateLimitTests {
  enum ResponseKind: CaseIterable {
    case permission, resetOnly, exhausted, retryAfter, status429

    var limited: Bool { self == .exhausted || self == .retryAfter || self == .status429 }

    var headers: [String: String] {
      switch self {
      case .permission, .status429: [:]
      case .resetOnly: ["X-RateLimit-Reset": "1234567890", "X-RateLimit-Remaining": "12"]
      case .exhausted: ["x-ratelimit-remaining": "0"]
      case .retryAfter: ["rEtRy-AfTeR": "30"]
      }
    }
  }

  enum Phase: CaseIterable {
    case metadata, noteWrite, fileWrite, noteVerification, fileVerification

    var hasFile: Bool { self == .fileWrite || self == .fileVerification }
    var afterWrite: Bool { self == .noteVerification || self == .fileVerification }
  }

  @Test(arguments: ResponseKind.allCases, Phase.allCases)
  func permissionRemainsPausedWhileThrottlingBacksOff(kind: ResponseKind, phase: Phase) async throws
  {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let queue = CaptureQueue(directory: folder)
    let file = folder.appending(path: "sample.csv")
    try Data("a,b".utf8).write(to: file)
    let attachment = phase.hasFile ? try queue.stage(file, as: .file) : nil
    let repo = Repository(id: 1, fullName: "example/notes", branch: "main")
    let draft = try InboxNote(
      capture: Capture(text: "Example", attachment: attachment), repository: repo)
    try queue.enqueue(draft)

    actor Server {
      var writes = 0

      func reply(_ request: URLRequest, kind: ResponseKind, phase: Phase) throws
        -> GitHubClient.Response
      {
        let url = try #require(request.url)
        if url.path == "/repos/example/notes", phase != .metadata {
          let metadata =
            #"{"id":1,"full_name":"example/notes","private":true,"visibility":"private","default_branch":"main"}"#
          return .init(status: 200, data: Data(metadata.utf8))
        }
        if request.httpMethod == "PUT" {
          writes += 1
          if phase.afterWrite {
            // A file requires a raw read after success. A lost note reply requires a Contents read.
            if phase.hasFile { return .init(status: 201, data: Data()) }
            throw URLError(.timedOut)
          }
        } else if phase.hasFile && writes == 0 {
          return .init(status: 404, data: Data())
        }
        let http = try #require(
          HTTPURLResponse(
            url: url, statusCode: kind == .status429 ? 429 : 403,
            httpVersion: nil, headerFields: kind.headers))
        return .init(http: http, data: Data())
      }
    }

    let server = Server()
    let client = GitHubClient { try await server.reply($0, kind: kind, phase: phase) }
    _ = await queue.deliver(draft.id, client: client) {
      GitHubAccount(repository: repo, token: "fixture")
    }
    let entry = try queue.read(draft.id)
    #expect(await server.writes == (phase == .metadata ? 0 : 1))
    #expect(entry.reason == (kind.limited ? .rateLimited : .accessDenied))
    #expect(entry.uncertain == phase.afterWrite)
    #expect(entry.bytes == draft.bytes)
    if kind.limited {
      #expect(entry.state == (phase.afterWrite ? .unconfirmed : .queued))
      let due = try #require(entry.nextAttempt)
      #expect(
        try queue.claim(draft.id, now: due.addingTimeInterval(-1), trigger: .activation) == nil)
      #expect(try queue.claim(draft.id, now: due, trigger: .scheduled) != nil)
    } else {
      #expect(entry.state == .paused)
      #expect(entry.nextAttempt == nil)
      #expect(try queue.claim(draft.id, now: .distantFuture, trigger: .scheduled) == nil)
    }
  }
}
