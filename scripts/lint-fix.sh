#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

swiftlint lint --config .swiftlint.yml --fix --quiet --no-cache
xcrun swift-format format --in-place --recursive --configuration .swift-format.json \
  App KnowledgeHubCore/{Package.swift,Sources,Tests}
exec scripts/lint-check.sh
