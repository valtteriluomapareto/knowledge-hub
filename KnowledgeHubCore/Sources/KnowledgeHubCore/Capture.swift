import Foundation

/// A draft from the editor or the iOS share sheet.
public struct Capture: Sendable {
  public var text: String
  public var comment: String
  public let sourceURL: URL?
  public let attachment: StagedAttachment?

  public init(
    text: String = "", comment: String = "", sourceURL: URL? = nil,
    attachment: StagedAttachment? = nil
  ) {
    self.text = text
    self.comment = comment
    self.sourceURL = sourceURL
    self.attachment = attachment
  }

  /// Trims the edges of each field and keeps internal Markdown whitespace intact.
  public var markdown: String {
    [text, comment]
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: "\n\n")
  }
}
