#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode=${1:-quick}
case "$mode" in
  quick|full) ;;
  *) echo "Usage: scripts/verify.sh [quick|full]" >&2; exit 2 ;;
esac

scripts/lint-check.sh
mkdir -p build
results=$(mktemp -d "$PWD/build/check.XXXXXXXX")
echo "Verification results: $results"
swift test --package-path KnowledgeHubCore -Xswiftc -warnings-as-errors \
  --disable-xctest --xunit-output "$results/core.xml"
# SwiftPM can add a -swift-testing suffix to the report filename.
if ! grep -q '<testcase ' "$results"/core*.xml; then
  echo "No package tests ran." >&2
  exit 1
fi

if [[ "$mode" == quick ]]; then exit 0; fi

project=(-project App/KnowledgeHub.xcodeproj -scheme KnowledgeHub
  -derivedDataPath "$PWD/build/DerivedData" -quiet)
destination=${SIMULATOR_DESTINATION:-platform=iOS Simulator,name=iPhone 17,OS=latest}
xcodebuild "${project[@]}" -configuration Debug -destination "$destination" \
  -resultBundlePath "$results/App.xcresult" test
xcrun xcresulttool get test-results summary --path "$results/App.xcresult" > "$results/app.json"
passed=$(plutil -extract passedTests raw -o - "$results/app.json")
if [[ "$passed" -lt 1 ]]; then
  echo "No simulator tests passed." >&2
  exit 1
fi
echo "Simulator tests passed: $passed"

xcodebuild "${project[@]}" -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
app=build/DerivedData/Build/Products/Release-iphoneos/KnowledgeHub.app
test -s "$app/PlugIns/KnowledgeHubShare.appex/KnowledgeHubShare"
test -s "$app/Assets.car"
if ! encryption=$(plutil -extract ITSAppUsesNonExemptEncryption raw -expect bool -o - "$app/Info.plist") ||
  [[ "$encryption" != false ]]; then
  echo "Expected Boolean false for ITSAppUsesNonExemptEncryption in the Release app." >&2
  exit 1
fi
echo "Unsigned Release app built with assets and embedded extension."
