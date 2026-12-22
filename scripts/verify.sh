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
python3 scripts/version.py --check-app "$app"
python3 -B scripts/check_privacy.py "$app"
if ! encryption=$(plutil -extract ITSAppUsesNonExemptEncryption raw -expect bool -o - "$app/Info.plist") ||
  [[ "$encryption" != false ]]; then
  echo "Expected Boolean false for ITSAppUsesNonExemptEncryption in the Release app." >&2
  exit 1
fi
echo "Unsigned Release app built with assets and embedded extension."

# Verify the actual Debug compiler inputs and the shipped binaries, including the extension.
intermediates=build/DerivedData/Build/Intermediates.noindex/KnowledgeHub.build/Debug-iphonesimulator
for target in KnowledgeHub KnowledgeHubShare; do
  for list in "$intermediates"/"$target".build/Objects-normal/*/"$target".SwiftFileList; do
    test -s "$list"
  done
done
for source in App/KnowledgeHub/SimulatorControl/*.swift; do
  if [[ $(head -n 1 "$source") != '#if DEBUG && targetEnvironment(simulator)' ]] ||
    [[ $(tail -n 1 "$source") != '#endif' ]] ||
    ! grep -Fq "$source" "$intermediates"/KnowledgeHub.build/Objects-normal/*/KnowledgeHub.SwiftFileList ||
    grep -Fq "$source" "$intermediates"/KnowledgeHubShare.build/Objects-normal/*/KnowledgeHubShare.SwiftFileList; then
    echo "Simulator control must be gated and exclusive to the app target." >&2
    exit 1
  fi
done
for binary in "$app/KnowledgeHub" "$app/PlugIns/KnowledgeHubShare.appex/KnowledgeHubShare"; do
  test -s "$binary"
  if LC_ALL=C grep -aEq 'ControlLaunch|--hub-fixture|FixtureRun|HubControl' "$binary"; then
    echo "Simulator controls detected in Release." >&2
    exit 1
  fi
done
python3 -B scripts/listing.py
python3 -B -m unittest discover -s scripts
echo "Simulator control boundaries verified."
