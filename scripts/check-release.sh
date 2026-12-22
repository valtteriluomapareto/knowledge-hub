#!/usr/bin/env bash
# Run from a checkout of the dispatch SHA, immediately before preparing a draft.
set -euo pipefail
[[ "$GITHUB_REF" == refs/heads/main && "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] || {
  echo "::error::Select the current main branch."
  exit 1
}
repo="repos/$GITHUB_REPOSITORY"
if [[ "${1:-}" != "--branch-only" ]]; then
  runs="$repo/actions/workflows/ci.yml/runs?branch=main&event=push&head_sha=$GITHUB_SHA"
  if ! gh api "$runs" | jq -e --arg sha "$GITHUB_SHA" '
    .workflow_runs | max_by(.run_number) |
    .head_sha == $sha and .status == "completed" and .conclusion == "success"
  ' >/dev/null; then
    echo "::error::The latest push CI for this commit must succeed."
    exit 1
  fi
fi
head=$(gh api "$repo/git/ref/heads/main" --jq '.object.sha')
if [[ "$head" != "$GITHUB_SHA" ]]; then
  echo "::error::main advanced. Dispatch a fresh run."
  exit 1
fi
