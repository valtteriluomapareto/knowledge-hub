# Knowledge Hub

Capture a web link or selected text from the iPhone share sheet, add a comment,
and save it as a Markdown file in a private GitHub repository. You can also start
a capture in the app. **Copy Markdown** works without a GitHub connection.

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

**Drafts are temporary.** If the result is uncertain, keep the editor open and use
**Check and retry** to check the same file before attempting another upload. Copy
the text and note the file path before closing. Starting over creates a new file.
Settings lets you change the repository, replace the token, or disconnect locally.
See [GitHub capture integration](CONTRIBUTING.md#github-capture-integration) for
signing, permissions and device checks.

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
