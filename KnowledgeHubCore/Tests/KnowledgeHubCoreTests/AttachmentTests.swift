import CoreGraphics
import Foundation
import Testing
@testable import KnowledgeHubCore

private let repo = Repository(id: 9, fullName: "sample/inbox", branch: "main")
private let metadata =
  #"{"id":9,"full_name":"sample/inbox","default_branch":"main","private":true,"visibility":"private"}"#
private let sample =
  Data(
    base64Encoded:
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
  ) ?? Data()

private actor Files {
  var content: [String: Data] = [:]
  var writes: [String] = []
  var dropReplies = Set<String>()
  var failRead = Set<String>()
  var denyNextVerification = false
  func denyVerification() { denyNextVerification = true }
  var corrupt = false
  var changeAfterFile = false

  func lose(_ path: String) { dropReplies.insert(path) }
  func replace(_ path: String, with data: Data?) { content[path] = data }
  func corruptUpload() { corrupt = true }
  func switchAfterUpload() { changeAfterFile = true }

  func respond(_ request: URLRequest) throws -> GitHubClient.Response {
    let path = try #require(request.url?.path)
    if path == "/repos/sample/inbox" {
      let body =
        changeAfterFile && !writes.isEmpty
        ? metadata.replacingOccurrences(of: "true", with: "false") : metadata
      return .init(status: 200, data: Data(body.utf8))
    }
    let file = String(path.dropFirst("/repos/sample/inbox/contents/".count))
    if request.httpMethod == "PUT" {
      let body = try #require(request.httpBody)
      let fields = try JSONDecoder().decode([String: String].self, from: body)
      #expect(fields["sha"] == nil)
      #expect(fields["branch"] == "main")
      #expect(content[file] == nil)
      let encoded = try #require(fields["content"])
      content[file] = corrupt ? Data("other".utf8) : Data(base64Encoded: encoded)
      writes.append(file)
      if dropReplies.remove(file) != nil {
        failRead.insert(file)
        throw URLError(.timedOut)
      }
      let reply = """
        {"content":{"path":"\(file)"},"commit":{"sha":"\(String(repeating:"a",count:40))"}}
        """
      return .init(status: 201, data: Data(reply.utf8))
    }
    #expect(request.url?.query == "ref=main")
    if failRead.remove(file) != nil { throw URLError(.timedOut) }
    guard let bytes = content[file] else { return .init(status: 404, data: Data()) }
    if denyNextVerification {
      denyNextVerification = false
      return .init(status: 403, data: Data())
    }
    if !file.hasPrefix("inbox/assets/") {
      let reply = """
        {"path":"\(file)","type":"file","encoding":"base64","content":"\(bytes.base64EncodedString())"}
        """
      return .init(status: 200, data: Data(reply.utf8))
    }
    #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github.raw+json")
    return .init(status: 200, data: bytes)
  }
  nonisolated var client: GitHubClient { GitHubClient { try await self.respond($0) } }
}

struct AttachmentTests {
  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  var queue: CaptureQueue { CaptureQueue(directory: folder) }
  private let server = Files()
  func clean() { try? FileManager.default.removeItem(at: folder) }
  func stage(_ data: Data = sample) throws -> StagedAttachment {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "input.png")
    try data.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    return try queue.stage(url, as: .png)
  }
  func enqueue(_ data: Data = sample) throws -> InboxNote {
    let attachment = try stage(data)
    let note = try InboxNote(
      capture: Capture(comment: "Original", attachment: attachment), repository: repo)
    try queue.enqueue(note)
    return note
  }
  func deliver(_ id: UUID) async -> SaveOutcome {
    await queue.deliver(id, client: server.client) {
      GitHubAccount(repository: repo, token: "fixture")
    }
  }
  func path(_ note: InboxNote) -> String { "inbox/assets/\(note.id.uuidString.lowercased()).png" }

  @Test func validatesBoundariesAndPreservesAttachmentOnlyDraft() throws {
    defer { clean() }
    for count in [1_000_000, 1_000_001, 9_999_999, 10_000_000] {
      let data = sample + Data(repeating: 0, count: count - sample.count)
      let staged = try stage(data)
      #expect(staged.info.size == count)
      #expect(staged.info.requiresApp == (count > 1_000_000))
      let note = try InboxNote(capture: Capture(attachment: staged), repository: repo)
      #expect(
        String(decoding: note.bytes, as: UTF8.self).contains(
          "](assets/\(note.id.uuidString.lowercased()).png)"))
    }
    #expect(throws: CaptureFailure.attachmentTooLarge) { try stage(Data(count: 10_000_001)) }
    #expect(throws: CaptureFailure.invalidAttachment) { try stage(Data()) }
    #expect(throws: CaptureFailure.invalidAttachment) { try stage(Data("fake".utf8)) }
  }

  @Test func lostResponsesResumeAtSamePaths() async throws {
    defer { clean() }
    let note = try enqueue(sample + Data(count: 1_000_001))
    await server.lose(path(note))
    await server.lose(note.path)
    #expect(await deliver(note.id) == .unconfirmed)
    #expect(await server.writes == [path(note)])
    #expect(await deliver(note.id) == .unconfirmed)
    #expect(try queue.read(note.id).attachmentVerified == true)
    #expect(await deliver(note.id) == .saved(commit: nil))
    #expect(await server.writes == [path(note), note.path])
    #expect(await server.content[note.path] == note.bytes)
    #expect(await server.content[path(note)] == sample + Data(count: 1_000_001))
    #expect(String(decoding: note.bytes, as: UTF8.self).hasSuffix("\n\nOriginal\n"))
    #expect(!FileManager.default.fileExists(atPath: queue.payload(note.id).path))
  }

  @Test func mismatchedBytesAfter201BlockNote() async throws {
    defer { clean() }
    let note = try enqueue()
    await server.corruptUpload()
    #expect(await deliver(note.id) == .conflict)
    #expect(await server.writes == [path(note)])
    #expect(FileManager.default.fileExists(atPath: queue.payload(note.id).path))
  }

  @Test func changedVisibilityBetweenWritesStopsPublication() async throws {
    defer { clean() }
    let note = try enqueue()
    await server.switchAfterUpload()
    #expect(await deliver(note.id) == .failed(.unsafeDestination))
    #expect(await server.writes == [path(note)])
  }

  @Test func replacedOrMissingAttachmentDoesNotPublishWithoutProof() async throws {
    defer { clean() }
    let note = try enqueue()
    await server.lose(path(note))
    _ = await deliver(note.id)
    await server.replace(path(note), with: nil)
    try FileManager.default.removeItem(at: queue.payload(note.id))
    #expect(await deliver(note.id) == .failed(.missingAttachment))
    await server.replace(path(note), with: Data("other".utf8))
    #expect(await deliver(note.id) == .conflict)
    #expect(await server.writes == [path(note)])
  }

  @Test func missingRemoteCanBeRestoredFromProtectedCopy() async throws {
    defer { clean() }
    let note = try enqueue()
    await server.lose(path(note))
    _ = await deliver(note.id)
    await server.replace(path(note), with: nil)
    guard case .saved = await deliver(note.id) else {
      Issue.record("Expected save")
      return
    }
    #expect(await server.writes == [path(note), path(note), note.path])
  }
}

extension AttachmentTests {
  @Test(arguments: [AttachmentInfo.Kind.jpeg, .heic, .pdf])
  func originalFileAndRelativeLink(_ kind: AttachmentInfo.Kind) async throws {
    defer { clean() }
    let bytes: Data
    if kind == .pdf {
      let output = NSMutableData()
      let consumer = try #require(CGDataConsumer(data: output))
      var box = CGRect(x: 0, y: 0, width: 64, height: 64)
      let pdf = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
      pdf.beginPDFPage(nil)
      pdf.fill(box)
      pdf.endPDFPage()
      pdf.closePDF()
      bytes = output as Data
    } else {
      // Synthetic 64x64 squares. CI runners need only an image reader, not an HEIC encoder.
      let fixture = try #require(
        Bundle.module.url(
          forResource: "fixture", withExtension: kind.rawValue, subdirectory: "Fixtures"))
      bytes = try Data(contentsOf: fixture)
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "source")
    try bytes.write(to: url)
    #expect(throws: CaptureFailure.invalidAttachment) { try queue.stage(url, as: .png) }
    let staged = try queue.stage(url, as: kind)
    let note = try InboxNote(capture: Capture(attachment: staged), repository: repo)
    try queue.enqueue(note)
    let relative = "assets/\(note.id.uuidString.lowercased()).\(kind.rawValue)"
    #expect(String(decoding: note.bytes, as: UTF8.self).contains("](\(relative))"))
    _ = await deliver(note.id)
    #expect(await server.content["inbox/" + relative] == bytes)
    #expect(await server.content[note.path] == note.bytes)
  }

  @Test func sameProviderFilenameGetsDistinctPathsAndDraftIsConsumed() throws {
    defer { clean() }
    let first = try enqueue()
    let second = try enqueue()
    #expect(first.path != second.path)
    #expect(try queue.read(first.id).attachmentPath != queue.read(second.id).attachmentPath)
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(!files.contains { $0.hasSuffix(".draft") })
    #expect(files.filter { $0.hasSuffix(".blob") }.count == 2)
  }

  @Test func oldQueuedNoteCanStillUpload() async throws {
    defer { clean() }
    let id = UUID()
    let data = Data("original".utf8)
    let original: [String: Any] = [
      "id": id.uuidString, "created": Date(),
      "repository": ["id": 9, "fullName": "sample/inbox", "branch": "main"] as [String: Any],
      "state": "queued", "bytes": data, "attempts": 0, "uncertain": false,
    ]
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0)
      .write(to: folder.appending(path: id.uuidString + ".plist"))
    let entry = try #require(try queue.entries().first)
    #expect(entry.attachment == nil)
    _ = await deliver(id)
    #expect(await server.content == [entry.path: data])
  }

  @Test func storageFailureKeepsDraftAndDoesNotAcknowledge() throws {
    defer { clean() }
    let file = try stage()
    let note = try InboxNote(capture: Capture(attachment: file), repository: repo)
    try FileManager.default.createDirectory(
      at: queue.payload(note.id), withIntermediateDirectories: true)
    #expect(throws: (any Error).self) { try queue.enqueue(note) }
    #expect(try queue.entries().isEmpty)
    #expect(try Data(contentsOf: file.url) == sample)
  }
}

extension AttachmentTests {
  @Test func cleanupPreservesPendingAndUnreadableRecords() throws {
    defer { clean() }
    let pending = try enqueue()
    let unreadable = try enqueue()
    try Data().write(to: folder.appending(path: unreadable.id.uuidString + ".plist"))
    let orphan = queue.payload(UUID())
    try sample.write(to: orphan)
    let draft = try stage()
    try queue.cleanAbandonedFiles()
    #expect(try Data(contentsOf: draft.url) == sample)
    let active = try stage()
    try queue.cleanAbandonedFiles(now: Date().addingTimeInterval(2 * 86_400), keeping: active)
    #expect(try Data(contentsOf: active.url) == sample)
    #expect(!FileManager.default.fileExists(atPath: draft.url.path))
    #expect(!FileManager.default.fileExists(atPath: orphan.path))
    #expect(try Data(contentsOf: queue.payload(pending.id)) == sample)
    #expect(try Data(contentsOf: queue.payload(unreadable.id)) == sample)
  }
}

extension AttachmentTests {
  @Test func deniedVerificationPreservesUncertaintyAndOriginalFile() async throws {
    defer { clean() }
    let note = try enqueue()
    await server.denyVerification()
    #expect(await deliver(note.id) == .failed(.accessDenied))
    let entry = try queue.read(note.id)
    #expect(entry.uncertain)
    #expect(entry.state == .paused)
    #expect(entry.reason == .accessDenied)
    #expect(try Data(contentsOf: queue.payload(note.id)) == sample)
    #expect(await server.writes == [path(note)])
    _ = await deliver(note.id)
    #expect(await server.writes == [path(note), note.path])
    #expect(try queue.read(note.id).state == .saved)
  }

  @Test func directSaveCannotPublishUnverifiedLink() async throws {
    defer { clean() }
    let note = try InboxNote(capture: Capture(attachment: stage()), repository: repo)
    let account = GitHubAccount(repository: repo, token: "fixture")
    let result = await server.client.save(note, using: account)
    #expect(result == .failed(.missingAttachment))
    #expect(await server.writes.isEmpty)
  }
}

extension AttachmentTests {
  @Test(arguments: ["CSV", "zip", "md", "", "x)y", "é", "extremelylongsuffix"])
  func regularFileSurvivesRetry(suffix: String) async throws {
    defer { clean() }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "private" + (suffix.isEmpty ? "" : "." + suffix))
    let bytes = Data("\u{feff}title,value\r\n\"a,b\",12\r\n".utf8)
    try bytes.write(to: url)
    let file = try queue.stage(url, as: .file)
    let note = try InboxNote(
      capture: Capture(comment: "Compare", attachment: file), repository: repo)
    try queue.enqueue(note)
    let ext = ["CSV", "zip", "md"].contains(suffix) ? suffix.lowercased() : "bin"
    let relative = "assets/\(note.id.uuidString.lowercased()).\(ext)"
    let asset = "inbox/" + relative
    let body = String(decoding: note.bytes, as: UTF8.self)
    #expect(body.contains("](\(relative))\n\nCompare"))
    #expect(!body.contains("private"))
    #expect(try queue.read(note.id).attachmentPath == asset)
    await server.lose(asset)
    #expect(await deliver(note.id) == .unconfirmed)
    _ = await deliver(note.id)
    #expect(await server.writes == [asset, note.path])
    #expect(await server.content[asset] == bytes)
    #expect(try queue.read(note.id).state == .saved)
  }

  @Test func regularFileBoundaries() throws {
    defer { clean() }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #expect(throws: CaptureFailure.invalidAttachment) { try queue.stage(folder, as: .file) }
    let url = folder.appending(path: "bad.png")
    try Data("invalid".utf8).write(to: url)
    #expect(throws: CaptureFailure.invalidAttachment) { try queue.stage(url, as: .file) }
    let raw = folder.appending(path: "opaque")
    try Data(count: 10_000_001).write(to: raw)
    #expect(throws: CaptureFailure.attachmentTooLarge) { try queue.stage(raw, as: .file) }
  }

  @Test func legacyAttachmentAndUnsafeDecodedSuffix() throws {
    defer { clean() }
    let note = try enqueue()
    let record = folder.appending(path: note.id.uuidString + ".plist")
    var plist = try #require(
      try PropertyListSerialization.propertyList(from: Data(contentsOf: record), format: nil)
        as? [String: Any])
    var info = try #require(plist["attachment"] as? [String: Any])
    info = info.filter { ["size", "kind", "digest"].contains($0.key) }
    func save() throws {
      plist["attachment"] = info
      try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        .write(to: record)
    }
    try save()
    #expect(try queue.read(note.id).attachmentPath == path(note))
    info["kind"] = "file"
    info["suffix"] = "../../evil"
    try save()
    #expect(
      try queue.read(note.id).attachmentPath
        == "inbox/assets/\(note.id.uuidString.lowercased()).bin")
  }
}
