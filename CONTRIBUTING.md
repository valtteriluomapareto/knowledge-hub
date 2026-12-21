# Contributing to Knowledge Hub

## Local setup

Use macOS with full Xcode and an iOS simulator runtime. CI selects the exact Xcode
version in [.xcode-version](.xcode-version). Locally, use that version or a newer
compatible release. Check the selection with `xcodebuild -version`.

Install SwiftLint with `brew install swiftlint`. The scripts use the selected Xcode's
`xcrun swift-format`. No package generator, credentials or signing team are needed
for simulator development. For an iPhone, choose the same development team for the
app and extension. Keep the extension identifier equal to the app identifier plus
`.share` if you change the app identifier for signing.

## Verification

Run from the repository root.

| Command | What it covers |
| --- | --- |
| `scripts/lint-check.sh` | Read-only formatting and strict SwiftLint checks |
| `scripts/lint-fix.sh` | Applies safe lint fixes, reformats Swift, then checks the result |
| `scripts/verify.sh quick` | Lint plus Swift Testing for the core package on macOS |
| `scripts/verify.sh full` | Quick checks, Debug simulator tests and an unsigned iOS Release build |

The default simulator is iPhone 17 on the latest installed runtime. To select a
different installed simulator, list available devices and supply its identifier.

```sh
xcrun simctl list devices available
SIMULATOR_DESTINATION='platform=iOS Simulator,id=YOUR-UDID' scripts/verify.sh full
```

Reports go under `build/check.*`. The [CI workflow](.github/workflows/ci.yml) runs
the full command for pull requests and pushes to main. It retains failure reports
for seven days. The Release build checks packaging and skips device signing.

## Changing the editor

Keep Markdown rules in the local package. Add tests there for new behavior.
The app and extension compile the same editor from `App/Shared`. Files in the
synchronized target folders join their targets automatically. The extension's
`Info.plist` is a build input and must stay out of Copy Bundle Resources.

Use Swift 6 with complete concurrency checking. The [formatter](.swift-format.json)
uses two spaces and a 100-character line length. [SwiftLint](.swiftlint.yml)
checks a focused set of correctness rules.

After changing share handling, also try a public link in Safari and selected text
in another app. Add a comment and paste the copied result into Notes. Check that
one blank line separates the fields, a blank draft disables copying, and closing
the extension returns to the host app. The automated bundle test checks registration
and versions without driving the share sheet.
