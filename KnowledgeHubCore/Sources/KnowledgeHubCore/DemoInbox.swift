import Foundation

/// The single UUID directory is both the session identifier and the local inbox.
/// App and extension resolve it once per editor. Only start may create a session.
public struct DemoInbox: Sendable {
  public static let repository = Repository(id: -1, fullName: "Demo/Fieldnotes", branch: "main")
  public let queue: CaptureQueue

  private init(root: URL, directory: URL) {
    queue = CaptureQueue(demoDirectory: directory, root: root)
  }

  private static func resolve(_ root: URL) throws -> DemoInbox? {
    let children = try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: [.isDirectoryKey]
    ).filter { $0.lastPathComponent != ".lock" }
    guard let folder = children.first else { return nil }
    guard children.count == 1, UUID(uuidString: folder.lastPathComponent) != nil,
      try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
    else { throw CaptureFailure.storage }
    return DemoInbox(root: root, directory: folder)
  }

  public static func current(in root: URL) throws -> DemoInbox? {
    try CaptureQueue(directory: root).locked { try resolve(root) }
  }

  public static func start(in root: URL) throws -> DemoInbox {
    try CaptureQueue(directory: root).locked {
      guard try resolve(root) == nil else { throw CaptureFailure.storage }
      let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
      return DemoInbox(root: root, directory: folder)
    }
  }

  public func end() throws {
    try queue.locked { try FileManager.default.removeItem(at: queue.directory) }
  }

  private var offlineFlag: URL { queue.directory.appending(path: "offline") }

  public func isOffline() throws -> Bool {
    try queue.locked { FileManager.default.fileExists(atPath: offlineFlag.path) }
  }

  public func setOffline(_ enabled: Bool) throws {
    try queue.locked {
      if enabled {
        try queue.persist(Data(), at: offlineFlag)
      } else if FileManager.default.fileExists(atPath: offlineFlag.path) {
        try FileManager.default.removeItem(at: offlineFlag)
      }
    }
  }

  /// Here the protected queue is the destination. Retain the immutable note and file.
  public func save(_ id: UUID) throws -> SaveOutcome {
    try queue.locked {
      var entry = try queue.read(id)
      guard entry.repository == Self.repository, entry.bytes != nil else {
        throw CaptureFailure.storage
      }
      if entry.state == .saved { return .saved(commit: nil) }
      guard entry.state == .queued else { throw CaptureFailure.storage }
      if FileManager.default.fileExists(atPath: offlineFlag.path) { return .queued }
      if entry.attachment != nil {
        guard FileManager.default.fileExists(atPath: queue.payload(id).path) else {
          throw CaptureFailure.storage
        }
      }
      entry.state = .saved
      try queue.write(entry)
      return .saved(commit: nil)
    }
  }

  public func markdown(_ id: UUID) throws -> String {
    let entry = try queue.read(id)
    guard entry.repository == Self.repository, entry.state == .saved, let bytes = entry.bytes
    else { throw CaptureFailure.storage }
    return String(decoding: bytes, as: UTF8.self)
  }
}
