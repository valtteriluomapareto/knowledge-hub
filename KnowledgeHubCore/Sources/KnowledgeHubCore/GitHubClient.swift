import Foundation

private final class BlockRedirects: NSObject, URLSessionTaskDelegate {
  private let progress: (@Sendable (Int) -> Void)?

  init(progress: (@Sendable (Int) -> Void)? = nil) {
    self.progress = progress
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
    totalBytesSent: Int64, totalBytesExpectedToSend: Int64
  ) {
    guard totalBytesExpectedToSend > 0 else { return }
    // Base64 accounts for roughly 4/7 of the round trip. Reserve the rest for verification.
    let percent = totalBytesSent * 56 / totalBytesExpectedToSend
    if percent > (totalBytesSent - bytesSent) * 56 / totalBytesExpectedToSend {
      progress?(Int(percent))
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

public struct GitHubClient: Sendable {
  struct Response: Sendable {
    let status: Int
    let data: Data
    let hasNext: Bool
    var verified: Bool?
    private var throttled = false

    init(status: Int, data: Data, hasNext: Bool = false) {
      self.status = status
      self.data = data
      self.hasNext = hasNext
    }

    init(http: HTTPURLResponse, data: Data) {
      self.init(
        status: http.statusCode, data: data,
        hasNext: Self.hasNextPage(http.value(forHTTPHeaderField: "Link")))
      guard status == 403 else { return }
      // A reset time is present even when the caller still has quota.
      let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining")
      let retry = http.value(forHTTPHeaderField: "Retry-After")
      throttled = remaining == "0" || (retry.flatMap(Int.init) ?? -1) >= 0
    }

    var failure: CaptureFailure {
      switch status {
      case 401: .authentication
      case 403: throttled ? .rateLimited : .accessDenied
      case 404: .repositoryNotFound
      case 429: .rateLimited
      case 408, 500..<600: .unavailable
      // GitHub answers a former repository name with a permanent redirect.
      case 301: .destinationChanged
      case 300..<400: .unsafeDestination
      default: .rejected
      }
    }

    static func hasNextPage(_ link: String?) -> Bool {
      link?.split(separator: ",").contains { entry in
        entry.split(separator: ";").dropFirst().contains {
          $0.trimmingCharacters(in: .whitespaces) == #"rel="next""#
        }
      } ?? false
    }
  }

  typealias Transport = @Sendable (URLRequest) async throws -> Response
  private enum Transfer: Sendable {
    case upload(URL, (@Sendable (Int) -> Void)?)
    case verify(AttachmentInfo, (@Sendable (Int) -> Void)?)
  }
  private let transport: @Sendable (URLRequest, Transfer?) async throws -> Response

  private var progress: (@Sendable (Int) -> Void)?

  public func reportingProgress(_ report: @escaping @Sendable (Int) -> Void) -> Self {
    var copy = self
    copy.progress = report
    return copy
  }

  private var authorize: (@Sendable (Bool) async throws -> Void)?

  /// The queue scopes a client to one claim so reads and writes share the same gate.
  func authorizingRequests(_ check: @escaping @Sendable (Bool) async throws -> Void) -> Self {
    var copy = self
    copy.authorize = check
    return copy
  }

  /// A missing response leaves a PUT uncertain. A failed gate never dispatches it.
  private func send(_ request: URLRequest, transfer: Transfer? = nil) async throws -> Response? {
    try Task.checkCancellation()
    try await authorize?(request.httpMethod == "PUT")
    try Task.checkCancellation()
    return try? await transport(request, transfer)
  }

  // Only test transports and simulated fixtures materialize entire synthetic requests.
  init(send: @escaping Transport) {
    self.transport = { request, transfer in
      var request = request
      if case .upload(let file, _) = transfer { request.httpBody = try Data(contentsOf: file) }
      var reply = try await send(request)
      if case .verify(let info, _) = transfer, reply.status == 200 {
        reply.verified = info.matches(reply.data)
      }
      return reply
    }
  }

  #if DEBUG && targetEnvironment(simulator)
    public static func simulated(
      _ respond: @escaping @Sendable (URLRequest) async throws -> (Int, Data)
    ) -> GitHubClient {
      GitHubClient { request in
        let (status, data) = try await respond(request)
        return Response(status: status, data: data)
      }
    }
  #endif

  public init() {
    self.init(configuration: .ephemeral)
  }

  static func sessions(configuration config: URLSessionConfiguration) -> (URLSession, URLSession) {
    config.urlCache = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 30
    let session = URLSession(configuration: config)
    config.timeoutIntervalForResource = 900
    return (session, URLSession(configuration: config))
  }

  init(configuration: URLSessionConfiguration) {
    let (session, transfers) = Self.sessions(configuration: configuration)
    transport = { request, transfer in
      let data: Data
      let response: URLResponse
      var verified: Bool?
      switch transfer {
      case .verify(let info, let progress):
        let (bytes, metadata) = try await transfers.bytes(for: request, delegate: BlockRedirects())
        defer { bytes.task.cancel() }
        response = metadata
        data = Data()
        if (metadata as? HTTPURLResponse)?.statusCode == 200 {
          verified = try await info.matchesStream(bytes, progress: progress)
        }
      case .upload(let file, let progress):
        (data, response) = try await transfers.upload(
          for: request, fromFile: file, delegate: BlockRedirects(progress: progress))
      case nil:
        (data, response) = try await session.data(for: request, delegate: BlockRedirects())
      }
      guard let response = response as? HTTPURLResponse, response.url == request.url else {
        throw CaptureFailure.unavailable
      }
      var reply = Response(http: response, data: data)
      reply.verified = verified
      return reply
    }
  }

  private struct Metadata: Decodable {
    let id: Int64
    let full_name: String
    let default_branch: String?
    let visibility: String?
    let `private`: Bool

    var destination: Repository? {
      guard self.private, visibility == "private", id > 0, GitHubClient.validFullName(full_name),
        let branch = default_branch, !branch.isEmpty
      else { return nil }
      return Repository(id: id, fullName: full_name, branch: branch)
    }
  }

  private static func validName(_ part: String) -> Bool {
    !part.isEmpty && part != "." && part != ".." && part.utf8.count <= 100
      && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
  }

  private static func validFullName(_ name: String) -> Bool {
    let parts = name.split(separator: "/", omittingEmptySubsequences: false)
    return parts.count == 2 && parts.allSatisfy { validName(String($0)) }
  }

  private func request(for name: String, token: String, path: String = "", branch: String? = nil)
    throws -> URLRequest
  {
    guard Self.validFullName(name) else { throw CaptureFailure.invalidSettings }
    let items = branch.map { [URLQueryItem(name: "ref", value: $0)] }
    return try request(path: "/repos/\(name)\(path)", token: token, items: items)
  }

  private func request(path: String, token: String, items: [URLQueryItem]?) throws -> URLRequest {
    guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
      throw CaptureFailure.invalidSettings
    }
    var components = URLComponents()
    components.scheme = "https"
    components.host = "api.github.com"
    components.path = path
    components.queryItems = items
    components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(
      of: "+", with: "%2B")
    guard let url = components.url else { throw CaptureFailure.invalidSettings }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
    request.setValue("KnowledgeHub-iOS", forHTTPHeaderField: "User-Agent")
    return request
  }

  /// Enumerate metadata only. Write permission is established by the first real save.
  public func repositories(token: String, beforePage: @Sendable () throws -> Void = {}) async throws
    -> [Repository]
  {
    var repositories: [Repository] = []
    var seen = Set<Int64>()
    var page = 1
    while true {
      // Only use the Link relation. Never forward a credential to a URL from a response.
      let query = try request(
        path: "/user/repos", token: token,
        items: [
          URLQueryItem(name: "visibility", value: "private"),
          URLQueryItem(name: "per_page", value: "100"),
          URLQueryItem(name: "page", value: String(page)),
        ])
      try beforePage()
      let response = try await get(query)
      guard let entries = try? JSONDecoder().decode([Metadata].self, from: response.data)
      else { throw CaptureFailure.unavailable }
      for entry in entries {
        if let repo = entry.destination, seen.insert(repo.id).inserted { repositories.append(repo) }
      }
      if !response.hasNext { return repositories }
      page += 1
    }
  }

  public func connect(repository: Repository, token: String) async throws -> GitHubAccount {
    let confirmed = try await metadata(name: repository.fullName, token: token)
    guard confirmed == repository else { throw CaptureFailure.destinationChanged }
    return GitHubAccount(repository: confirmed, token: token)
  }

  private func get(_ query: URLRequest) async throws -> Response {
    try Task.checkCancellation()
    guard let response = try await send(query) else {
      try Task.checkCancellation()
      throw CaptureFailure.offline
    }
    try Task.checkCancellation()
    guard response.status == 200 else { throw response.failure }
    return response
  }

  private func metadata(name: String, token: String) async throws -> Repository {
    let response = try await get(request(for: name, token: token))
    guard let metadata = try? JSONDecoder().decode(Metadata.self, from: response.data),
      let repo = metadata.destination, repo.fullName.lowercased() == name.lowercased()
    else { throw CaptureFailure.unsafeDestination }
    return repo
  }

  /// A retry must check the same file before attempting a second create.
  public func save(
    _ note: InboxNote, using account: GitHubAccount, recheck: Bool = false,
    beforeWrite: @Sendable () async throws -> Void = {}
  ) async
    -> SaveOutcome
  {
    do {
      return try await saveNote(note, using: account, recheck: recheck, beforeWrite: beforeWrite)
    } catch is UnverifiedWrite {
      return .unconfirmed
    } catch let error as CaptureFailure { return .failed(error) } catch {
      return .failed(.unavailable)
    }
  }

  func saveNote(
    _ note: InboxNote, using account: GitHubAccount, recheck: Bool,
    beforeWrite: @Sendable () async throws -> Void = {}
  ) async throws -> SaveOutcome {
    guard note.attachment == nil else { return .failed(.missingAttachment) }
    let repo = note.repository
    guard repo == account.repository else { return .failed(.destinationChanged) }
    guard try await metadata(name: repo.fullName, token: account.token) == repo else {
      return .failed(.destinationChanged)
    }
    if recheck {
      switch try await inspect(note, token: account.token) {
      case .matches: return .saved(commit: nil)
      case .different: return .conflict
      case .unknown: return .unconfirmed
      case .missing: break
      }
      guard try await metadata(name: repo.fullName, token: account.token) == repo else {
        return .failed(.destinationChanged)
      }
    }
    var put = try request(
      for: repo.fullName, token: account.token, path: "/contents/\(note.path)")
    put.httpMethod = "PUT"
    put.setValue("application/json", forHTTPHeaderField: "Content-Type")
    // Omit sha: this request must never replace a file.
    put.httpBody = try JSONEncoder().encode([
      "branch": repo.branch, "message": "Save inbox note",
      "content": note.bytes.base64EncodedString(),
    ])
    try await beforeWrite()
    try Task.checkCancellation()
    return try await create(put, note: note, token: account.token)
  }

  private struct Receipt: Decodable {
    struct File: Decodable { let path: String }
    struct Commit: Decodable { let sha: String }
    let content: File
    let commit: Commit
  }

  private func create(_ put: URLRequest, note: InboxNote, token: String) async throws -> SaveOutcome
  {
    var rejection: CaptureFailure?
    if let response = try await send(put) {
      let status = response.status
      if status == 201, let receipt = try? JSONDecoder().decode(Receipt.self, from: response.data),
        receipt.content.path == note.path, receipt.commit.sha.count == 40,
        receipt.commit.sha.allSatisfy(\.isHexDigit)
      {
        return .saved(commit: receipt.commit.sha)
      }
      if status == 409 || status == 422 {
        rejection = status == 409 ? .unavailable : .rejected
      } else if (300..<500).contains(status) && status != 408 {
        return .failed(response.failure)
      }
    }
    guard !Task.isCancelled else { return .unconfirmed }
    let verification: Inspection
    do {
      verification = try await inspect(note, token: token)
    } catch let error as CaptureFailure {
      throw UnverifiedWrite(reason: error)
    }
    switch verification {
    case .matches: return .saved(commit: nil)
    case .different: return .conflict
    case .missing: return rejection.map(SaveOutcome.failed) ?? .unconfirmed
    case .unknown: return .unconfirmed
    }
  }

  enum Inspection { case matches, different, missing, unknown }
  private struct StoredFile: Decodable {
    let path: String
    let type: String
    let encoding: String
    let content: String
  }

  func inspect(_ note: InboxNote, token: String) async throws -> Inspection {
    let repo = note.repository
    guard !Task.isCancelled,
      let query = try? request(
        for: repo.fullName, token: token, path: "/contents/\(note.path)", branch: repo.branch),
      let response = try await send(query)
    else { return .unknown }
    switch response.status {
    case 404: return .missing
    case 401, 403, 429, 300..<400: throw response.failure
    default: break
    }
    guard response.status == 200,
      let file = try? JSONDecoder().decode(StoredFile.self, from: response.data),
      file.type == "file", file.path == note.path, file.encoding == "base64",
      let bytes = Data(base64Encoded: file.content.components(separatedBy: .newlines).joined())
    else { return .unknown }
    return bytes == note.bytes ? .matches : .different
  }
}

extension GitHubClient {
  struct UnverifiedWrite: Error { let reason: CaptureFailure }

  func inspectAttachment(
    _ info: AttachmentInfo, path: String, repository: Repository, token: String
  ) async throws -> Inspection {
    var query = try request(
      for: repository.fullName, token: token, path: "/contents/" + path, branch: repository.branch)
    query.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
    try Task.checkCancellation()
    guard let response = try await send(query, transfer: .verify(info, progress)) else {
      return .unknown
    }
    try Task.checkCancellation()
    switch response.status {
    case 200:
      guard let verified = response.verified else { return .unknown }
      return verified ? .matches : .different
    case 404: return .missing
    case 401, 403, 429, 300..<400: throw response.failure
    default: return .unknown
    }
  }

  /// Only a matching raw read permits the note to be published, including after a 201.
  func ensureAttachment(
    _ info: AttachmentInfo, path: String, repository: Repository,
    account: GitHubAccount, local: URL, existingNote: InboxNote?
  ) async throws -> SaveOutcome? {
    guard repository == account.repository else { throw CaptureFailure.destinationChanged }
    let token = account.token
    _ = try await connect(repository: repository, token: token)
    switch try await inspectAttachment(info, path: path, repository: repository, token: token) {
    case .matches: return nil
    case .different: return .conflict
    case .unknown: return .unconfirmed
    case .missing: break
    }

    // A missing asset alone is not permission to repair it. The original
    // note must also be missing or identical. Recheck it again after upload.
    if let existingNote {
      switch try await inspect(existingNote, token: token) {
      case .matches, .missing: break
      case .different: return .conflict
      case .unknown: return .failed(.unavailable)
      }
    }

    var put = try request(for: repository.fullName, token: token, path: "/contents/" + path)
    put.httpMethod = "PUT"
    put.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let response: Response?
    do {
      let body = try info.makeUpload(from: local, branch: repository.branch)
      defer { try? FileManager.default.removeItem(at: body) }
      _ = try await connect(repository: repository, token: token)
      try Task.checkCancellation()
      response = try await send(put, transfer: .upload(body, progress))
    }
    try Task.checkCancellation()
    if let response, (300..<500).contains(response.status),
      ![408, 409, 422].contains(response.status)
    {
      return .failed(response.failure)
    }
    let verification: Inspection
    do {
      verification = try await inspectAttachment(
        info, path: path, repository: repository, token: token)
    } catch let error as CaptureFailure {
      throw UnverifiedWrite(reason: error)
    }
    switch verification {
    case .matches: return nil
    case .different: return .conflict
    case .missing: return response?.status == 422 ? .failed(.rejected) : .unconfirmed
    case .unknown: return .unconfirmed
    }
  }
}
