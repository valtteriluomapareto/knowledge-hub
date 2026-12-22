import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct AttachmentInfo: Codable, Sendable {
  public enum Kind: String, Codable, CaseIterable, Sendable {
    case jpeg = "jpg", png, heic, pdf, file

    public var type: UTType {
      switch self {
      case .jpeg: .jpeg
      case .png: .png
      case .heic: .heic
      case .pdf: .pdf
      case .file: .data
      }
    }
  }

  public static let limit = 10_000_000
  public let kind: Kind
  public let size: Int
  private let digest: Data
  public var requiresApp: Bool { size > 1_000_000 }
  private let suffix: String?

  // Only a short extension can cross into a repository path, including after decoding.
  private static func normalized(_ suffix: String?) -> String {
    guard let suffix, (1...16).contains(suffix.utf8.count),
      suffix.utf8.allSatisfy({
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
      })
    else { return "bin" }
    return suffix.lowercased()
  }

  private var fileExtension: String { kind == .file ? Self.normalized(suffix) : kind.rawValue }

  public var label: String { kind == .jpeg ? "JPEG" : fileExtension.uppercased() }

  public func relativePath(_ id: UUID) -> String {
    "assets/\(id.uuidString.lowercased()).\(fileExtension)"
  }

  func matches(_ data: Data) -> Bool {
    data.count == size && Data(SHA256.hash(data: data)) == digest
  }

  init(kind: Kind, data: Data, suffix: String? = nil) throws {
    guard !data.isEmpty else { throw CaptureFailure.invalidAttachment }
    guard data.count <= Self.limit else { throw CaptureFailure.attachmentTooLarge }
    if kind == .pdf {
      guard let provider = CGDataProvider(data: data as CFData),
        let document = CGPDFDocument(provider), document.numberOfPages > 0
      else {
        throw CaptureFailure.invalidAttachment
      }
    } else if kind != .file {
      guard let image = CGImageSourceCreateWithData(data as CFData, nil),
        let type = CGImageSourceGetType(image), type as String == kind.type.identifier,
        CGImageSourceGetCount(image) > 0, CGImageSourceGetStatus(image) == .statusComplete,
        CGImageSourceCopyPropertiesAtIndex(image, 0, nil) != nil
      else { throw CaptureFailure.invalidAttachment }
    }
    self.kind = kind
    self.suffix = kind == .file ? Self.normalized(suffix) : nil
    size = data.count
    digest = Data(SHA256.hash(data: data))
  }
}

/// The provider URL expires when its callback returns. Only this protected draft outlives it.
public final class StagedAttachment: Sendable {
  public let info: AttachmentInfo
  let url: URL

  init(info: AttachmentInfo, url: URL) {
    self.info = info
    self.url = url
  }
  deinit { try? FileManager.default.removeItem(at: url) }
}

extension CaptureQueue {
  public func stage(_ url: URL, as kind: AttachmentInfo.Kind, fallbackExtension: String? = nil)
    throws -> StagedAttachment
  {
    let data: Data
    do {
      guard url.isFileURL,
        try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
      else { throw CaptureFailure.invalidAttachment }
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      let size = try file.seekToEnd()
      guard size <= AttachmentInfo.limit else { throw CaptureFailure.attachmentTooLarge }
      try file.seek(toOffset: 0)
      guard let bytes = try file.read(upToCount: AttachmentInfo.limit + 1), bytes.count == size
      else {
        throw CaptureFailure.invalidAttachment
      }
      data = bytes
    } catch { throw error as? CaptureFailure ?? .invalidAttachment }
    let ext = url.pathExtension.isEmpty ? fallbackExtension : url.pathExtension
    let known = ext.flatMap { UTType(filenameExtension: $0) }.flatMap { type in
      AttachmentInfo.Kind.allCases.first { $0 != .file && type.conforms(to: $0.type) }
    }
    let info = try AttachmentInfo(
      kind: kind == .file ? known ?? .file : kind, data: data, suffix: ext)
    let target = directory.appending(path: UUID().uuidString + ".draft")
    do {
      try locked { try persist(data, at: target) }
      return StagedAttachment(info: info, url: target)
    } catch { throw CaptureFailure.storage }
  }

  func payload(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".blob") }

  func localFile(_ id: UUID, matching info: AttachmentInfo) throws -> Data {
    guard let data = try? Data(contentsOf: payload(id), options: .mappedIfSafe), info.matches(data)
    else { throw CaptureFailure.missingAttachment }
    return data
  }
}

extension CaptureQueue {
  /// An extension can be terminated before deinit or between the two local writes.
  public func cleanAbandonedFiles(now: Date = Date(), keeping active: StagedAttachment? = nil)
    throws
  {
    let manager = FileManager.default
    guard manager.fileExists(atPath: directory.path) else { return }
    let urls = try manager.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
    for url in urls where url.pathExtension == "draft" || url.pathExtension == "blob" {
      guard url.lastPathComponent != active?.url.lastPathComponent,
        let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
        let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
          .contentModificationDate,
        now.timeIntervalSince(date) > 86_400
      else { continue }
      try locked {
        if url.pathExtension == "blob" {
          do {
            guard try read(id).state == .saved else { return }
          } catch CocoaError.fileReadNoSuchFile {
            // The extension exited before creating a record.
          } catch { return }
        }
        try? manager.removeItem(at: url)
      }
    }
  }
}
