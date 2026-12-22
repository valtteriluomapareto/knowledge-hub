import Foundation
import KnowledgeHubCore
import Security

protocol AccountStore: Sendable {
  func read() async throws -> GitHubAccount?
  func store(_ account: GitHubAccount, ifCurrent: @Sendable () throws -> Void) async throws
  func remove() async throws
}

/// One item keeps the token and its validated destination together across both processes.
actor AccountKeychain: AccountStore {
  static let shared = AccountKeychain()
  private let service: String

  init(service: String = "KnowledgeHub.GitHub") {
    self.service = service
  }

  private func query() throws -> [String: Any] {
    guard let group = Bundle.main.infoDictionary?["KnowledgeHubKeychainGroup"] as? String,
      !group.isEmpty, !group.contains("$")
    else { throw CaptureFailure.keychain }
    return [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: "destination",
      kSecAttrAccessGroup as String: group,
    ]
  }

  func read() throws -> GitHubAccount? {
    var search = try query()
    search[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(search as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data,
      let account = try? JSONDecoder().decode(GitHubAccount.self, from: data)
    else { throw CaptureFailure.keychain }
    return account
  }

  func store(_ account: GitHubAccount, ifCurrent: @Sendable () throws -> Void = {}) throws {
    try Task.checkCancellation()
    let search = try query()
    let values: [String: Any] = [
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      kSecValueData as String: try JSONEncoder().encode(account),
    ]
    try ifCurrent()
    var status = SecItemUpdate(search as CFDictionary, values as CFDictionary)
    if status == errSecItemNotFound {
      let item = search.merging(values) { _, new in new }
      try ifCurrent()
      status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw CaptureFailure.keychain }
  }

  func remove() throws {
    let status = SecItemDelete(try query() as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw CaptureFailure.keychain
    }
  }
}
