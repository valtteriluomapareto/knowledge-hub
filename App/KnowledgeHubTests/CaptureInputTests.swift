import Foundation
import Testing
@testable import KnowledgeHub

@MainActor
struct CaptureInputTests {
  @Test func urlTakesPriorityOverTitle() async throws {
    let source = try #require(URL(string: "https://example.org/bike"))
    let input = await ShareInput.load(
      [NSItemProvider(object: "Title" as NSString), NSItemProvider(object: source as NSURL)])
    #expect(input?.sourceURL == source)
    #expect(input?.text == source.absoluteString)
  }

  @Test func plainTextFallback() async {
    let bad = NSItemProvider()
    bad.registerItem(forTypeIdentifier: "public.url") { callback, _, _ in
      callback?(nil, CocoaError(.fileReadCorruptFile))
    }
    let input = await ShareInput.load([bad, NSItemProvider(object: "Text" as NSString)])
    #expect(input?.text == "Text")
    #expect(input?.sourceURL == nil)
    #expect(await ShareInput.load([]) == nil)
    #expect(
      await ShareInput.load([NSItemProvider(object: URL(fileURLWithPath: "/tmp/file") as NSURL)])
        == nil)
  }
}

extension CaptureInputTests {
  @Test func validTextCanStartWithFileLabel() async {
    let input = await ShareInput.load([], fallback: "File: quarterly report")
    #expect(input?.text == "File: quarterly report")
  }
}
