import KnowledgeHubCore

enum SettingsIntent: String, Identifiable {
  case open = "Open Settings"
  case updateToken = "Update token"
  case checkConnection = "Check connection"
  case changeRepository = "Change repository"
  case connect = "Connect to GitHub"

  var id: String { rawValue }
}

/// Only presented for a capture that has been retained on this iPhone.
struct RecoveryGuidance {
  enum Action: Equatable {
    case finish, retry, checkAndRetry, settings(SettingsIntent)
  }
  let title: String
  let detail: String
  let action: Action
  let canRetryOffline: Bool

  init(
    outcome: SaveOutcome, reason: CaptureFailure?, repository: Repository, connected: Repository?,
    sharing: Bool, queueOnly: Bool = false
  ) {
    let next: Action
    let instructions: String
    let sameRepository = connected?.id == repository.id
    let reconnect =
      "Reconnect \(repository.displayName) on the \(repository.branch) branch in Uplink to resume this capture."
    switch reason {
    case .authentication:
      title = "GitHub rejected your token"
      instructions =
        sharing
        ? "In Uplink, open Settings → Update token. Then retry this capture from History."
        : "Update the token for \(repository.displayName), then retry from History."
      next = .settings(.updateToken)
    case .accessDenied:
      title = "Access denied"
      instructions =
        "Check repository access and Contents read and write permission. In Uplink, open Settings → Update token."
      next = .settings(.updateToken)
    case .repositoryNotFound:
      title = "Repository not found"
      instructions =
        "GitHub returned 404. Your token may lack access. In Uplink, check the repository in Settings and update the token if needed."
      next = .settings(.checkConnection)
    case .destinationChanged:
      title = "Your destination changed"
      instructions =
        sameRepository
        ? "\(repository.displayName) may have been renamed, or its default branch may no longer be \(repository.branch). In Uplink, open Settings → Change repository and choose it again to resume this capture."
        : reconnect + " It won’t move to a different repository."
      next = .settings(.changeRepository)
    case .unconfigured:
      title = "Connect to GitHub"
      instructions = "Connect the original private repository in Uplink to resume this capture."
      next = .settings(.connect)
    case .unsafeDestination:
      title = "Check repository privacy"
      instructions =
        "The original repository must be private. Restore privacy before retrying in Uplink."
      next = .settings(.checkConnection)
    case .rejected, .invalidSettings:
      title = "Check your GitHub settings"
      instructions =
        reason == .rejected
        ? CaptureFailure.rejected.message : CaptureFailure.invalidSettings.message
      next = .settings(.open)
    case .keychain:
      title = "Can’t access Keychain"
      instructions = "Unlock this iPhone and try again."
      next = .retry
    case .offline:
      title = "You’re offline"
      instructions =
        sharing
        ? "Open Uplink when you’re back online to resume the upload."
        : "Keep Uplink open when you’re back online to resume the upload."
      next = .finish
    case .rateLimited:
      title = "GitHub is limiting requests"
      instructions =
        "Open Uplink in a few minutes. The upload will resume when GitHub accepts requests again."
      next = .finish
    case .unavailable:
      title = "GitHub is unavailable"
      instructions = "Open Uplink later to resume the upload."
      next = .finish
    case .uploadStorage:
      title = "Free up space"
      instructions = "Free up space on this iPhone, then retry in Uplink."
      next = sharing ? .finish : .retry
    case .missingAttachment:
      title = "Original file unavailable"
      instructions = CaptureFailure.missingAttachment.message
      next = .checkAndRetry
    case nil:
      title = outcome == .unconfirmed ? "Check the original path" : "Ready to upload"
      instructions =
        outcome == .unconfirmed
        ? ""
        : sharing
          ? "Open Uplink to finish uploading this capture."
          : "Keep Uplink open to finish uploading this capture."
      next = .finish
    case .invalidAttachment, .multipleAttachments, .attachmentTooLarge, .linkCredentials,
      .invalidCapture, .tooLarge, .storage:
      // Input and local-storage errors normally stay in the unsaved editor.
      title = "Check your capture"
      instructions = reason?.message ?? ""
      next = .finish
    }

    canRetryOffline = outcome == .queued && reason == .offline && !sharing
    if queueOnly {
      action = .finish
      detail =
        outcome == .queued && reason == nil
        ? instructions
        : [instructions, "Open Uplink → History to check this upload."].filter { !$0.isEmpty }
          .joined(separator: " ")
    } else if !sharing, !sameRepository, case .settings = next {
      // The retry delay may outlive a Settings change. Never verify the new repository
      // or suggest replacing its token to recover work at a previous destination.
      action = .settings(connected == nil ? .connect : .changeRepository)
      detail =
        reason == .repositoryNotFound
        ? "GitHub returned 404. Your token may lack access. " + reconnect : reconnect
    } else {
      detail = instructions
      if outcome == .unconfirmed {
        action = .checkAndRetry
      } else if sharing, case .settings = next {
        action = .finish
      } else {
        action = next
      }
    }
  }
}
