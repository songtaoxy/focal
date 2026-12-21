#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

echo "[1/3] Running architecture & hygiene lint..."
make -C "$REPO_ROOT/ops" lint

echo "[2/3] Running Swift 6 core tests..."
make -C "$REPO_ROOT/ops" test-core

if command -v xcodegen >/dev/null 2>&1; then
  echo "[3/3] Generating Xcode project via XcodeGen..."
  make -C "$REPO_ROOT/ops" generate
else
  echo "[3/3] xcodegen not installed; skipping project generation."
fi

echo "All M0 quality gates passed."
