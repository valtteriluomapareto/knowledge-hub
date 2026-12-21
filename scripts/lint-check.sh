#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

xcrun swift-format lint --strict --recursive --configuration .swift-format.json \
  App KnowledgeHubCore/{Package.swift,Sources,Tests}
swiftlint lint --config .swiftlint.yml --strict --quiet --no-cache
