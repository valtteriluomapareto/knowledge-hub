import CryptoKit
import Foundation

extension AttachmentInfo {
  // All non-final blocks must be multiples of three for concatenated Base64.
  static func copyChunks(_ input: FileHandle, size: Int, consume: (Data) throws -> Void) throws
    -> Data
  {
    var hash = SHA256()
    var remaining = size
    while remaining > 0 {
      try Task.checkCancellation()
      let count = min(192 * 1024, remaining)
      try autoreleasepool {
        var block = Data()
        while block.count < count {
          guard let bytes = try input.read(upToCount: count - block.count), !bytes.isEmpty else {
            throw CaptureFailure.invalidAttachment
          }
          if block.isEmpty { block = bytes } else { block.append(bytes) }
        }
        hash.update(data: block)
        try consume(block)
      }
      remaining -= count
    }
    guard (try input.read(upToCount: 1))?.isEmpty != false else {
      throw CaptureFailure.invalidAttachment
    }
    return Data(hash.finalize())
  }

  func matchesFile(_ url: URL) throws -> Bool {
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    return try Self.copyChunks(input, size: size) { _ in } == digest
  }

  // The protected request file lives next to the payload, outside backups.
  func makeUpload(from payload: URL, branch: String) throws -> URL {
    guard let input = try? FileHandle(forReadingFrom: payload) else {
      throw CaptureFailure.missingAttachment
    }
    defer { try? input.close() }
    let url = payload.deletingLastPathComponent().appending(path: UUID().uuidString + ".upload")
    do {
      var options: Data.WritingOptions = .withoutOverwriting
      #if os(iOS)
        options.insert(.completeFileProtection)
      #endif
      let encodedBranch = String(decoding: try JSONEncoder().encode(branch), as: UTF8.self)
      let prefix = #"{"branch":\#(encodedBranch),"message":"Save inbox attachment","content":""#
      try Data(prefix.utf8).write(to: url, options: options)
      let output = try FileHandle(forWritingTo: url)
      defer { try? output.close() }
      try output.seekToEnd()
      let actual = try Self.copyChunks(input, size: size) { chunk in
        try output.write(contentsOf: chunk.base64EncodedData())
      }
      guard actual == digest else { throw CaptureFailure.missingAttachment }
      try output.write(contentsOf: Data("\"}".utf8))
      try output.close()
      return url
    } catch {
      try? FileManager.default.removeItem(at: url)
      try Task.checkCancellation()
      if error is CaptureFailure { throw CaptureFailure.missingAttachment }
      throw CaptureFailure.uploadStorage
    }
  }

  func matchesStream<Bytes: AsyncSequence>(
    _ bytes: Bytes, progress: (@Sendable (Int) -> Void)? = nil
  ) async throws -> Bool
  where Bytes.Element == UInt8 {
    var hash = SHA256()
    var buffer = Data()
    let chunk = 64 * 1024
    buffer.reserveCapacity(chunk)
    var count = 0
    for try await byte in bytes {
      count += 1
      guard count <= size else { return false }
      buffer.append(byte)
      if buffer.count == chunk {
        try Task.checkCancellation()
        let percent = count * 43 / size
        if percent > (count - chunk) * 43 / size { progress?(56 + percent) }
        hash.update(data: buffer)
        buffer.removeAll(keepingCapacity: true)
      }
    }
    // A cancelled async sequence can terminate with a normal end-of-stream.
    try Task.checkCancellation()
    hash.update(data: buffer)
    return count == size && Data(hash.finalize()) == digest
  }
}
