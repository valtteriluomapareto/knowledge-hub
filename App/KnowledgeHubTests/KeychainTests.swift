import Foundation
import KnowledgeHubCore
import Testing
@testable import KnowledgeHub

struct KeychainTests {
  @Test func targetsDeclareSameGroup() throws {
    let app = Bundle.main
    let plugIns = try #require(app.builtInPlugInsURL)
    let ext = try #require(Bundle(url: plugIns.appending(path: "KnowledgeHubShare.appex")))
    let group = try #require(app.infoDictionary?["KnowledgeHubKeychainGroup"] as? String)
    #expect(group.hasSuffix("knowledgehub.shared"))
    #expect(ext.infoDictionary?["KnowledgeHubKeychainGroup"] as? String == group)
  }

  @Test func isolatedKeychainRoundTrip() async throws {
    let keychain = AccountKeychain(service: "test-\(UUID())")
    let account = GitHubAccount(
      repository: Repository(id: 1, fullName: "test/notes", branch: "main"), token: "fixture")
    #expect(try await keychain.read() == nil)
    try await keychain.store(account)
    #expect(try await keychain.read()?.repository == account.repository)
    try await keychain.store(GitHubAccount(repository: account.repository, token: "replacement"))
    let saved = try await keychain.read()
    #expect(saved?.token == "replacement")
    try await keychain.remove()
    try await keychain.remove()
    #expect(try await keychain.read() == nil)
  }
}
