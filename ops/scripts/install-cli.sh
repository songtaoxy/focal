#!/usr/bin/env bash
set -euo pipefail

APP_SLUG="focal"
SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -P "${SCRIPT_DIR}/../.." && pwd)"
CTL="${SCRIPT_DIR}/app-ctl.sh"
BIN_DIR="${CLI_BIN_DIR:-${HOME}/.local/bin}"

chmod +x "${CTL}" "${SCRIPT_DIR}/app-clean.sh" "${REPO_ROOT}/ops/release/build_mac_app_clt.sh"
mkdir -p "${BIN_DIR}"

for cmd in "${APP_SLUG}" "${APP_SLUG}build" "${APP_SLUG}start" "${APP_SLUG}stop" "${APP_SLUG}clean"; do
  ln -sf "${CTL}" "${BIN_DIR}/${cmd}"
  echo "Installed: ${BIN_DIR}/${cmd} -> ${CTL}"
done

if [[ ":${PATH}:" != *":${BIN_DIR}:"* ]]; then
  echo "NOTE: Add 'export PATH=\"\$HOME/.local/bin:\$PATH\"' to ~/.zshrc if not already present."
fi
