# Knowledge Hub

Capture a web link, selected text, image or PDF from the iPhone share sheet, add a comment,
and save it as a Markdown file in a private GitHub repository. You can also start
a text capture in the app. **Copy Markdown** works offline for text and links.

<img src="docs/images/new-capture.png" width="270" alt="Knowledge Hub editor with a sample note, comment and private repository destination">

## Try it

1. Open [App/KnowledgeHub.xcodeproj](App/KnowledgeHub.xcodeproj) in Xcode.
2. Select the **KnowledgeHub** scheme and an iPhone simulator running iOS 18 or later.
3. Enter a note and comment and tap **Copy Markdown** to try it without an account.
4. To save notes, choose **Connect GitHub**. Paste a fine-grained token scoped to
   your initialized private notes repository with **Contents** read and write.
   Tap **Continue**, check the repository and branch, then tap **Connect**.
   The app and share extension use the same device-only Keychain item.
5. In Safari tap **Share**, choose **Knowledge Hub** under **More** if needed, add
   a comment and tap **Save to GitHub**. Each save creates a Markdown file in
   `inbox/` on the default branch. The file retains the original shared URL even
   if you edit the body. Copy Markdown copies the visible body and comment only.

## Photos and documents

Share one JPEG, PNG, HEIC or PDF from Photos or Files. The maximum size is
10,000,000 bytes. Add a comment if you like. Knowledge Hub keeps the bytes
supplied by the sharing app, including embedded metadata such as location.
For files over 1,000,000 bytes, tap **Queue on iPhone** and open Knowledge Hub
to finish uploading. This keeps large uploads out of the share extension.

The file goes to `inbox/assets/<id>.<extension>`. Knowledge Hub reads it back
and checks its contents before creating `inbox/<id>.md` with a relative link.
History shows both paths while the save is pending. A retry rechecks the file
and can restore it from the local copy. If the contents differ, the upload stops.
The two writes are separate commits, so a failed note can leave a file in GitHub.
Knowledge Hub never deletes that file.

<img src="docs/images/share-attachment.png" width="270" alt="Share editor with an example 2.4 MB PNG, comment and Queue on iPhone button">

## Offline saves

Tap **Save to GitHub** before closing. Unsaved edits are temporary. **Queued** means
the exact note and original private destination are stored on this device. **Saved**
means GitHub confirmed the write or the file matched byte for byte. If local storage
fails, keep the editor open and try again. For text and links you can also use
**Copy Markdown**.

Reopen Knowledge Hub while online and unlocked to resume. The app retries transient
failures while active. Reconnecting alone doesn’t wake a closed app. After an
interruption it may take two minutes for an abandoned upload to become eligible.
**Check and retry** checks the original path before writing and never overwrites a
different file. Switching repositories won’t redirect pending notes. Restore the
original destination to resume them. Disconnecting removes the credential and
keeps pending work. A request already in flight may still reach GitHub.

The app and extension share protected, backup-excluded App Group storage. Tokens
stay in the device-only Keychain. Confirmed notes leave a local receipt containing
the ID, time and destination. The app removes the local body and file
after confirmation. Deleting the app can remove pending captures.

Settings lets you change the repository, replace the token, or disconnect locally.
See [GitHub capture integration](CONTRIBUTING.md#github-capture-integration) for
signing, permissions and device checks.

## History and recovery

Tap the clock on **New capture** to see captures from both the app and share
extension, newest first. Each row keeps the original time, repository, branch and
path. **Retry** and **Check and retry** can upload a missing file. A file with
different contents stays untouched. **Clear completed history** forgets only
local saved receipts. It never removes pending work or GitHub files.

In Settings, **Check connection** reads repository metadata and checks the
repository ID, private visibility and default branch. It does not write a file
or establish write access.

<img src="docs/images/history.png" width="270" alt="Queued, unconfirmed and saved entries with their original repository and path">

## Project layout

| Location | Responsibility |
| --- | --- |
| [KnowledgeHubCore](KnowledgeHubCore) | Local Swift package for capture data, Markdown and platform-independent tests |
| [App/KnowledgeHub](App/KnowledgeHub) | SwiftUI application entry point and assets |
| [App/KnowledgeHubShare](App/KnowledgeHubShare) | Share sheet input, presentation and completion |
| [App/Shared](App/Shared) | Shared editor, save session and Keychain integration |
| [App/KnowledgeHubTests](App/KnowledgeHubTests) | Hosted simulator tests for setup, capture and packaging |

Run `scripts/verify.sh quick` for the core package or `scripts/verify.sh full` for the
app and extension. See [Contributing](CONTRIBUTING.md) for prerequisites and signing.

## License

[MIT](LICENSE) © 2026 Valtteri Luoma
