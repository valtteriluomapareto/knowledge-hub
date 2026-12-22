#!/usr/bin/env bash
set -euo pipefail
case "$BUMP" in
  major|minor|patch) ;;
  *) echo "::error::Choose major, minor or patch."; exit 1 ;;
esac
scripts/check-release.sh --branch-only
git diff --quiet HEAD
project=App/KnowledgeHub.xcodeproj/project.pbxproj
version=$(python3 -B scripts/version.py --bump "$BUMP")
[[ "$(git diff --name-only HEAD)" == "$project" ]]
branch="release/bump-$version"
git add -- "$project"
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit -m "Bump Uplink to $version"
# An empty expected value only permits creating a new ref. Never update a prior bump.
ref="refs/heads/$branch"
if [[ -n "$(git ls-remote --heads origin "$ref")" ]]; then
  echo "::error::The version branch already exists. Review the existing branch."
  exit 1
fi
git push --force-with-lease="$ref:" origin "HEAD:$ref"
echo "[Open a PR for Uplink $version]($GITHUB_SERVER_URL/$GITHUB_REPOSITORY/compare/main...$branch?expand=1)" >> "$GITHUB_STEP_SUMMARY"
