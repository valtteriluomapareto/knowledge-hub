import Foundation
import KnowledgeHubCore
import UniformTypeIdentifiers

@MainActor
enum ShareInput {
  private static func webLink(_ providers: [NSItemProvider]) async -> Capture? {
    for provider in providers
    where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
      && !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    {
      guard !Task.isCancelled else { return nil }
      if let value = await string(from: provider, type: .url),
        let url = URL(string: value), Capture.isWebURL(url), !Task.isCancelled
      {
        return Capture(text: url.absoluteString, sourceURL: url)
      }
    }
    return nil
  }

  private static func text(_ providers: [NSItemProvider], fallback: String?) async -> Capture? {
    for provider in providers
    where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
      guard !Task.isCancelled else { return nil }
      if let text = await string(from: provider, type: .plainText), let capture = plainText(text) {
        return capture
      }
    }
    return plainText(fallback)
  }

  private static func plainText(_ text: String?) -> Capture? {
    guard !Task.isCancelled, let text else { return nil }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.lowercased().hasPrefix("file:/") else { return nil }
    return Capture(text: text)
  }

  private static func string(from provider: NSItemProvider, type: UTType) async -> String? {
    if type == .url, provider.canLoadObject(ofClass: NSURL.self) {
      let loaded: String? = await withCheckedContinuation { continuation in
        provider.loadObject(ofClass: NSURL.self) { value, _ in
          continuation.resume(returning: (value as? URL)?.absoluteString)
        }
      }
      if let loaded { return loaded }
    }
    return await withCheckedContinuation { continuation in
      provider.loadItem(forTypeIdentifier: type.identifier) { value, error in
        let text: String?
        switch value {
        case let url as URL: text = url.absoluteString
        case let string as String: text = string
        case let data as Data: text = String(data: data, encoding: .utf8)
        default: text = nil
        }
        continuation.resume(returning: error == nil ? text : nil)
      }
    }
  }
}

extension ShareInput {
  static func capture(
    _ providers: [NSItemProvider], fallback: String? = nil,
    queue: CaptureQueue? = InboxService.sharedQueue
  ) async throws -> Capture {
    // A shared page may include a preview image, even on a separate provider.
    if let link = await webLink(providers) { return link }
    try Task.checkCancellation()
    // Count providers, not multiple type representations of the same item.
    let files = providers.filter { provider in
      func has(_ type: UTType) -> Bool {
        provider.hasItemConformingToTypeIdentifier(type.identifier)
      }
      return [.image, .pdf, .fileURL, .movie, .audio, .archive].contains(where: has)
        || (!has(.plainText) && !has(.url))
    }
    if let provider = files.first {
      guard providers.count == 1 else { throw CaptureFailure.multipleAttachments }
      let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
      guard
        let kind = types.compactMap({ type in
          AttachmentInfo.Kind.allCases.first { type.conforms(to: $0.type) }
        }).first
      else { throw CaptureFailure.invalidAttachment }
      guard let queue else { throw CaptureFailure.storage }
      try Task.checkCancellation()
      let file: StagedAttachment = try await withCheckedThrowingContinuation { continuation in
        provider.loadFileRepresentation(forTypeIdentifier: kind.type.identifier) { url, error in
          guard let url, error == nil else {
            continuation.resume(throwing: CaptureFailure.invalidAttachment)
            return
          }
          // The system is free to remove the source as soon as this callback returns.
          continuation.resume(with: Result { try queue.stage(url, as: kind) })
        }
      }
      try Task.checkCancellation()
      return Capture(attachment: file)
    }
    guard let draft = await text(providers, fallback: fallback) else {
      throw CaptureFailure.invalidAttachment
    }
    return draft
  }
}
