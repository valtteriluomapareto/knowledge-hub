import Foundation
import Testing

struct ShareExtensionTests {
  @Test func appEmbedsMatchingShareExtension() throws {
    let app = Bundle.main
    let plugIns = try #require(app.builtInPlugInsURL)
    let share = try #require(Bundle(url: plugIns.appending(path: "KnowledgeHubShare.appex")))
    let identifier = try #require(app.bundleIdentifier)
    #expect(share.bundleIdentifier == identifier + ".share")
    for key in ["CFBundleVersion", "CFBundleShortVersionString"] {
      let value = try #require(app.infoDictionary?[key] as? String)
      #expect(share.infoDictionary?[key] as? String == value)
    }

    let config = try #require(share.infoDictionary?["NSExtension"] as? [String: Any])
    #expect(config["NSExtensionPointIdentifier"] as? String == "com.apple.share-services")
    #expect(
      config["NSExtensionPrincipalClass"] as? String == "KnowledgeHubShare.ShareViewController")
    let attributes = try #require(config["NSExtensionAttributes"] as? [String: Any])
    let rules = try #require(attributes["NSExtensionActivationRule"] as? [String: Any])
    #expect(rules["NSExtensionActivationSupportsImageWithMaxCount"] as? Int == 1)
    #expect(rules["NSExtensionActivationSupportsFileWithMaxCount"] as? Int == 1)
    #expect(rules["NSExtensionActivationSupportsText"] as? Bool == true)
    #expect(rules["NSExtensionActivationSupportsWebURLWithMaxCount"] as? Int == 1)
  }
}
