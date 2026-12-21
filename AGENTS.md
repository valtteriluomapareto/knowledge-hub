# Working in Knowledge Hub

Read [README.md](README.md) for current behavior and [CONTRIBUTING.md](CONTRIBUTING.md)
for build commands, signing and manual share-sheet checks.

- Keep KnowledgeHubCore independent of SwiftUI, UIKit and extension lifecycle APIs.
  Exercise its public behavior with Swift Testing. Use deterministic inputs.
- Keep shared views in App/Shared and host-specific code in the corresponding target.
  Shared code must use APIs available to app extensions.
- Preserve the source and user comment when formatting. Keep credentials, private
  captures and signing material out of code, logs, tests and build reports.
- Change shared versions and Swift settings at project level. Keep the local package
  linked to both targets and the KnowledgeHub scheme shared.
- Run scripts/verify.sh quick for package changes and scripts/verify.sh full for
  app, extension, project or workflow changes. Report the checks run and any gaps.
- Update the README when capture or storage behavior changes.
