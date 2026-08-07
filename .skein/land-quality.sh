#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$repo_root"

git diff --check
scripts/acceptance-regressions.sh
scripts/acceptance.sh --release-index "$repo_root/millstrand-release-index.json"
scripts/acceptance-local-override.sh --release-index "$repo_root/millstrand-release-index.json"
