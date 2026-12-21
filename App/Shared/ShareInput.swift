import Foundation
import KnowledgeHubCore
import UniformTypeIdentifiers

@MainActor
enum ShareInput {
  static func load(_ providers: [NSItemProvider], fallback: String? = nil) async -> Capture? {
    for provider in providers
    where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
      guard !Task.isCancelled else { return nil }
      if let value = await string(from: provider, type: .url),
        let url = URL(string: value), Capture.isWebURL(url), !Task.isCancelled
      {
        return Capture(text: url.absoluteString, sourceURL: url)
      }
    }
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
