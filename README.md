# Uplink – Knowledge Capture

Save web links, selected text and files as Markdown notes in a private GitHub
repository. Open Uplink on your iPhone or start a capture from the share sheet.

<img src="docs/images/first-use.png" width="240" alt="Uplink first use with a single Connect to GitHub button">

## Try it

1. Open [App/KnowledgeHub.xcodeproj](App/KnowledgeHub.xcodeproj) in Xcode.
2. Select the **KnowledgeHub** scheme and an iPhone simulator running iOS 18 or later.
3. Tap **Connect to GitHub**. Paste an expiring fine-grained token scoped to a
   dedicated, initialized private notes repository. **Contents** read and write
   access covers the entire repository, including files outside `inbox/`. Tap **Continue**,
   check the repository and branch, then tap **Connect** and **Done**.
   The app and share extension use the same device-only Keychain item.
4. Type a note, paste a link or tap the paperclip to add a file. Add an optional
   comment and tap **Save to GitHub**. Each save creates a Markdown file in
   `inbox/` on the default branch. The save button stays above the keyboard.
5. From another app tap **Share**, then **Uplink** (look under **More**
   if needed). The GitHub note retains the original shared URL even if you
   edit the body. If prompted to connect first, finish setup in Uplink
   and share the item again. Uplink checks for a destination before importing a
   shared file. If the Keychain is locked, unlock your iPhone and tap **Try again**.

<img src="docs/images/new-capture.png" width="270" alt="New capture with link or text, optional comment and a private destination">

In the share sheet, swipe down to dismiss an unchanged capture. Once you
edit or start saving, use Close and confirm before leaving. Closing a queued
capture keeps its note and attachment available for upload.

Shared text and links over 1,000,000 UTF-8 bytes are rejected without truncation.
The final Markdown note must also fit within that limit, including the source,
metadata and comment.

## Private links

Uplink rejects standalone HTTP and HTTPS links containing a username or password.
Before saving a link with common token, signature or access-code parameters or
a potentially private fragment, Uplink shows a preview with those details removed.
Review the edited text and the original source. Remove the details, keep the
original explicitly, or cancel to continue editing. Removing details may break a
link. Saving the original can leave those details in Git history. Readable section
anchors such as `#browser_compatibility` pass without review. Long ones with
acronyms, dots, long words or several numbers may still ask.

This check covers standalone links in the body and comment, the shared source
and exact copies of that source in prose. Review other text and files yourself.
Offline retries use the version you chose.

## Markdown notes

When a web link fills the body or comment, Uplink adds Markdown angle brackets
in the saved note to keep trailing characters such as `_` and `)` in the link.
Recovery copy keeps the visible link without those extra brackets. Start a field
with four spaces or a tab to preserve an indented code block, including URLs
inside it.

## Photos and documents

Select **Choose from Photos** or **Choose from Files** from the paperclip menu,
or share from another app. Attach one nonempty regular file, including CSV, ZIP,
spreadsheets, images and PDFs. If another app shares only a filename, a local
URL or plain text, use **Choose from Files** to attach the original. Replacing or
removing the attachment keeps your text and comment. The default limit is
10 MB (10,000,000 bytes). Uplink keeps the bytes
supplied by the sharing app, including embedded metadata such as location.
In the share sheet, for files over 1,000,000 bytes tap **Queue on iPhone** and open Uplink
to finish uploading. In the app, use **Save to GitHub** for all sizes. This keeps large uploads out of the share extension.

If GitHub accepts an upload but verification fails, **Save unconfirmed**
shows the reason immediately when available. The file may already be on GitHub. Restore access
and use **Check and retry** to check the original path before uploading again.

### Large attachments

In **Settings → Allow large attachments**, raise the limit for the app’s
Photos and Files pickers to **40 MB (40,000,000 bytes)**. The switch is off
by default. The share sheet always accepts up to 10 MB. For larger files
use the paperclip inside Uplink. Turning the switch off leaves
previously accepted files available for upload and retry.

Keep the app open and unlocked. A 40 MB upload needs about 53 MB of temporary
space in addition to the local file. Uploading and checking it transfers about
93 MB before any retries. Large files also increase repository size, and
repository rules may impose a lower limit.

The file goes to `inbox/assets/<id>.<extension>`. The editor displays the filename
while the draft is open. Uplink leaves the name out of queue records and
repository paths. Missing or unusual extensions use `.bin`. Some formats download
when you follow the link. Uplink reads the file back
and checks its contents before creating `inbox/<id>.md` with a relative link.
History shows both paths while the save is pending. A retry rechecks the file
and can restore it from the local copy. If the contents differ, the upload stops.
The two writes are separate commits, so a failed note can leave a file in GitHub.
Uplink never deletes that file.

<img src="docs/images/share-attachment.png" width="270" alt="Share editor with an example 2.4 MB PDF, comment and Queue on iPhone button">

## Offline saves

Tap **Save to GitHub** before closing. Unsaved edits are temporary. **Queued** means
the exact note and original private destination are stored on this device. **Saved**
means GitHub confirmed the write or the file matched byte for byte. If local storage
fails, keep the editor open and try again. For text and links, **Copy Markdown** is available during save recovery only. It copies the visible body and comment, so copy the original URL separately if you edited it.

Reopen Uplink while online and unlocked to resume. The app retries transient
failures while active. Opening Settings or briefly leaving Uplink pauses new
uploads while the current queued transfer can finish. iOS may still suspend the
app in the background. Reopening Uplink or closing Settings respects the next
automatic retry time. Reconnecting alone doesn’t wake a closed app. After an
interruption it may take two minutes for an abandoned upload to become eligible.
**Check and retry** checks the original path before writing and never overwrites a
different file. Switching repositories won’t redirect pending notes. Reconnect the
original repository to resume them.

If you rename the repository or its default branch on GitHub, saves pause until you
choose it again under **Settings → Change repository**. Pending notes then follow
the same repository to its new name and branch. If an earlier attempt may have
reached the old branch, Uplink checks there first to avoid a second copy.

Disconnecting removes the credential and
keeps pending work. A request already in flight may still reach GitHub.
Uplink checks the current destination and token before each follow-up request,
including reads that confirm a previous upload. If GitHub reports a rate limit,
Uplink waits a minute before automatically retrying. A permission failure pauses
the upload. Check repository access before retrying.

The app and extension share protected, backup-excluded App Group storage. Tokens
stay in the device-only Keychain. Confirmed notes leave a local receipt containing
the ID, time and destination. The app removes the local body and file
after confirmation. Deleting the app can remove pending captures.

Disconnecting in Settings removes the token from this iPhone. Revoke the
token on GitHub separately. Pending notes and attachments stay in History.
An upload in progress may finish. Reconnecting to the original repository
can resume eligible uploads automatically.

In History, **Discard from iPhone** stops retries and deletes one unsaved note
and its local attachment after confirmation. It leaves files on GitHub alone.
If an upload was attempted, including one that was refused or found a conflict, the
confirmation warns that this may be your only copy and shows the path to check first.
Uplink never discards a capture on its own. Wait for an active upload or conflict
check to finish before discarding.

The recovery screen explains what blocked the upload and keeps its original
repository and branch visible. If GitHub rejects the token, use **Settings →
Update token** in Uplink and retry from History. A 404 can mean the token
lacks repository access. Check the original repository and permissions.
In the share sheet, **Done** closes a stored capture without discarding it.
For a large shared file, open Uplink to finish the upload.

Settings shows pending counts and original destinations before you switch.
A warning appears if any records can’t be read. You can also replace the token
or disconnect locally.
See [GitHub capture integration](CONTRIBUTING.md#github-capture-integration) for
signing, permissions and device checks.

## History and recovery

**New capture** shows a tappable summary while captures are uploading, waiting
or need attention. It shows counts without note contents. Tap the summary or
the clock to see History for both the app and share extension, newest first. Each row keeps the original time, repository, branch and
path. **Retry** and **Check and retry** can upload a missing file. A file with
different contents stays untouched. After a **File conflict**, automatic retries
stop. Move the different file aside in GitHub or restore its matching contents.
Choose **Check and retry** in the editor or History to compare the original
paths again. Uplink can upload missing files and accept exact matches. If it
cannot confirm the repair, retry manually when ready.

**Clear completed history** forgets only
local saved receipts. It never removes pending work or GitHub files.

In Settings, **Saved destination** shows the repository configured on this iPhone.
Tap **Check connection** to verify its ID, private visibility and default branch
with GitHub. This check does not write a file or establish write access.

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
