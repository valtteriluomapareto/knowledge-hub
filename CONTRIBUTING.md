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

## Pull Requests

Follow this workflow for each agent-authored PR unless the user explicitly
requests a different flow. Keep unrelated changes separate. Each PR needs its
own review and passing checks on its latest commit.

### Standard review

1. Record the scope, compatibility constraints and validation plan in the existing
   task or issue. Use Silta for registered work. If there is no task or issue,
   share the plan in chat.
2. Ask three independent subagents to review the same plan. Give each reviewer
   the relevant constraints and the brief below.
3. Reconcile their findings and update the plan before implementing.
4. Write meaningful tests before production changes whenever practical. For a bug
   fix, show that the regression test fails for the expected reason on the old
   code, then passes with the fix. Explain exceptions such as documentation-only
   changes. Avoid tests that just repeat the implementation or prose.
5. Have the same three reviewers examine the implementation against the updated
   plan. Resolve actionable findings, rerun affected checks and record each
   reviewer's conclusions and the disposition of their findings. If reviewers
   are unavailable, disclose the gap. Self-review cannot replace independent review.
6. Include the change, rationale, test results and documentation impact in the PR.
   For UI changes, add a screenshot or short recording when practical. Merge only
   after resolving actionable findings and confirming green CI on the current head.

| Reviewer | Review brief |
| --- | --- |
| Senior Architect | Check responsibilities, dependencies, data flow and concurrency across the core package, app and Share Extension. Flag compatibility risks. |
| Senior Tester | Check correctness, failure modes, edge cases and regression coverage. Distinguish what the package tests, simulator tests and manual checks actually prove. |
| Pragmatic Developer | Check that the change solves the stated need. Challenge unnecessary scope, abstractions and safeguards. Recommend the smallest sufficient solution. |

Every Pragmatic Developer review must use the [local YAGNI skill](.claude/skills/yagni/SKILL.md),
including plan reviews, implementation reviews and the exception below. For each
finding give the trigger, evidence, likelihood × impact score and recommendation.
The stopping rule ends optional rounds only. Required reviews, tests, CI and
unresolved blockers still apply.

### Small performance PRs

A single Pragmatic Developer may review the implementation without a separate
plan review only when **all** of these conditions hold.

- The PR is size S, solely improves performance and preserves behavior.
- Tests count the affected operations, and existing regression checks cover the change.
- The change preserves those checks, existing compatibility guarantees, persisted
  formats, capture behavior, privacy protections and share-sheet contracts.
- The task or issue already records the decisions, scope, compatibility constraints
  and validation budgets. No explicit requirement calls for additional reviewers
  or a separate plan review.

The reviewer checks behavior, operation counts, budgets and complexity using YAGNI.
The standard requirements for tests, resolved findings, recorded outcomes and
green CI on the current head still apply.
