# Knowledge Hub

Capture a link or selected text from the iPhone share sheet, add a comment, and copy
the result as Markdown. Open the app directly to start with a blank note.

**Drafts are temporary.** Tap **Copy Markdown** before closing, then paste the note
where you want to keep it. The app has no local inbox, GitHub connection or upload queue.

## Try it

1. Open [App/KnowledgeHub.xcodeproj](App/KnowledgeHub.xcodeproj) in Xcode.
2. Select the **KnowledgeHub** scheme and an iPhone simulator running iOS 18 or later.
3. Run the app, enter a link and a comment, and tap **Copy Markdown**.
4. In Safari, tap **Share**, choose **Knowledge Hub** under **More** if needed, and
   check that the link appears in the editor.

## Project layout

| Location | Responsibility |
| --- | --- |
| [KnowledgeHubCore](KnowledgeHubCore) | Local Swift package for capture data, Markdown and platform-independent tests |
| [App/KnowledgeHub](App/KnowledgeHub) | SwiftUI application entry point and assets |
| [App/KnowledgeHubShare](App/KnowledgeHubShare) | Share sheet input, presentation and completion |
| [App/Shared](App/Shared) | SwiftUI editor compiled into both targets |
| [App/KnowledgeHubTests](App/KnowledgeHubTests) | Simulator checks against the installed app bundle |

Run `scripts/verify.sh quick` for the core package or `scripts/verify.sh full` for the
app and extension. See [Contributing](CONTRIBUTING.md) for prerequisites and signing.

## License

[MIT](LICENSE) © 2026 Valtteri Luoma
