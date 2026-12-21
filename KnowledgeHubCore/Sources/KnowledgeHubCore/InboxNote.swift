import Foundation

public struct Repository: Codable, Equatable, Sendable {
  public let id: Int64
  public let fullName: String
  public let branch: String

  public init(id: Int64, fullName: String, branch: String) {
    self.id = id
    self.fullName = fullName
    self.branch = branch
  }
}

public struct GitHubAccount: Codable, Sendable, CustomStringConvertible,
  CustomDebugStringConvertible
{
  public let repository: Repository
  public let token: String
  public var description: String { "GitHubAccount(redacted)" }
  public var debugDescription: String { description }

  public init(repository: Repository, token: String) {
    self.repository = repository
    self.token = token
  }
}

public enum CaptureFailure: String, Codable, Error, Equatable, Sendable {
  case storage, invalidCapture, tooLarge, invalidSettings, unconfigured, keychain
  case authentication, accessDenied, unavailable, unsafeDestination, destinationChanged
  case offline, rateLimited, rejected
}

public enum SaveOutcome: Equatable, Sendable {
  /// Read-back confirmation proves the file exists but does not give the creating commit.
  case saved(commit: String?)
  case queued
  case failed(CaptureFailure)
  case conflict
  case unconfirmed
}

/// Freeze all inputs to a single create operation, including the path used for recovery.
public struct InboxNote: Sendable {
  public let id: UUID
  public let created: Date
  init(entry: QueueEntry, bytes: Data) {
    id = entry.id
    created = entry.created
    repository = entry.repository
    path = entry.path
    self.bytes = bytes
  }
  public let repository: Repository
  public let path: String
  public let bytes: Data

  public init(capture: Capture, repository: Repository, id: UUID = UUID(), created: Date = Date())
    throws
  {
    guard !capture.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw CaptureFailure.invalidCapture
    }
    self.repository = repository
    self.id = id
    self.created = created
    let identifier = id.uuidString.lowercased()
    path = "inbox/\(identifier).md"
    var lines = [
      "---", "id: \"\(identifier)\"", "created: \"\(created.ISO8601Format())\"",
      "author: \"Manual\"", "channel: \"ios-app\"",
    ]
    if let url = capture.sourceURL {
      guard Capture.isWebURL(url) else { throw CaptureFailure.invalidCapture }
      // JSON double-quoted scalars are valid YAML, including query strings and fragments.
      let encoder = JSONEncoder()
      encoder.outputFormatting = .withoutEscapingSlashes
      let quoted = String(decoding: try encoder.encode(url.absoluteString), as: UTF8.self)
      lines.append("source_url: \(quoted)")
    }
    lines += ["category: null", "---", "", capture.markdown, ""]
    bytes = Data(lines.joined(separator: "\n").utf8)
    // Keep retry verification within GitHub's inline Contents API response limit.
    guard bytes.count <= 1_000_000 else { throw CaptureFailure.tooLarge }
  }
}

extension Capture {
  public static func isWebURL(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else {
      return false
    }
    return ["http", "https"].contains(scheme) && url.user == nil && url.password == nil
  }
}
