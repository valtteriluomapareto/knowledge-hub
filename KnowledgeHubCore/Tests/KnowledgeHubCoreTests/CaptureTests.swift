import KnowledgeHubCore
import Testing

struct CaptureTests {
  @Test func separatesLinkAndComment() {
    let capture = Capture(text: "https://example.com/bike", comment: "Compare with Grizl")
    #expect(capture.markdown == "https://example.com/bike\n\nCompare with Grizl")
  }

  @Test func omitsEmptyComment() {
    #expect(Capture(text: "Hello", comment: "  ").markdown == "Hello")
  }

  @Test func ignoresBlankDraft() {
    #expect(Capture(text: " \n ", comment: "\t").markdown.isEmpty)
  }

  @Test func acceptsCommentAlone() {
    #expect(Capture(comment: "  A thought\n").markdown == "A thought")
  }

  @Test func preservesInternalWhitespaceAndUnicode() {
    let draft = Capture(text: " \n# Pyörä  \n  - 🚲\n", comment: "  One\n\nTwo ")
    #expect(draft.markdown == "# Pyörä  \n  - 🚲\n\nOne\n\nTwo")
  }
}
