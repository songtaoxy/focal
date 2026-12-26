#!/usr/bin/env bash
set -euo pipefail

APP_SLUG="focal"
APP_NAME="Focal"
PROCESS_NAME="FocalMac"
BUNDLE_ID="com.focal.app.FocalMac"

SOURCE_PATH="${BASH_SOURCE[0]}"
while [ -L "$SOURCE_PATH" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE_PATH")" && pwd)"
  SOURCE_PATH="$(readlink "$SOURCE_PATH")"
  [[ "$SOURCE_PATH" != /* ]] && SOURCE_PATH="$DIR/$SOURCE_PATH"
done
SCRIPT_DIR="$(cd -P "$(dirname "$SOURCE_PATH")" && pwd)"
APP_HOME="${APP_HOME:-$(cd "${SCRIPT_DIR}/../.." && pwd)}"
GENERATED_DIR="${APP_HOME}/ops/.generated"
APP_BUNDLE="${GENERATED_DIR}/FocalMac.app"
APP_ICON="${APP_BUNDLE}/Contents/Resources/Focal.icns"
BUILD_SCRIPT="${APP_HOME}/ops/release/build_mac_app_clt.sh"

find_running_pids() {
  pgrep -x "${PROCESS_NAME}" 2>/dev/null || true
}

cmd_lint() {
  echo "[${APP_SLUG}] Running architecture lint..."
  python3 "${APP_HOME}/tools/lint/verify_architecture.py"
}

cmd_stop() {
  local pids
  pids="$(find_running_pids)"
  if [[ -z "${pids}" ]]; then
    echo "[${APP_SLUG}stop] No running ${PROCESS_NAME} process found."
    return 0
  fi

  echo "[${APP_SLUG}stop] Stopping ${PROCESS_NAME} (PID: $(echo "${pids}" | tr '\n' ' ' | sed 's/ *$//'))..."
  osascript -e "tell application id \"${BUNDLE_ID}\" to quit" >/dev/null 2>&1 || true
  pkill -TERM -x "${PROCESS_NAME}" 2>/dev/null || true
  for _ in $(seq 1 30); do
    if [[ -z "$(find_running_pids)" ]]; then
      break
    fi
    sleep 0.1
  done
  if [[ -n "$(find_running_pids)" ]]; then
    echo "[${APP_SLUG}stop] Escalating to SIGKILL..."
    pkill -KILL -x "${PROCESS_NAME}" 2>/dev/null || true
    sleep 0.2
  fi
  echo "[${APP_SLUG}stop] ${PROCESS_NAME} stopped."
}

cmd_compile() {
  local config="${1:-debug}"
  echo "[${APP_SLUG}build] Building ${PROCESS_NAME}.app (${config}, Xcode-less CLT)..."
  bash "${BUILD_SCRIPT}" "${config}"
}

cmd_start() {
  local force_build=0
  local stop_only=0
  local config="debug"

  for arg in "$@"; do
    case "$arg" in
      -b|--build) force_build=1 ;;
      -r|--release) config="release" ;;
      -s|--stop) stop_only=1 ;;
      -h|--help)
        cat <<'EOF'
Usage: focalstart [options]
  (default)       Stop existing FocalMac, rebuild if app/icon missing or icon changed, and open FocalMac.app
  -b, --build     Force rebuild via Command Line Tools before starting
  -r, --release   Use release configuration when building
  -s, --stop      Stop existing FocalMac process without restarting
  -h, --help      Show this help message
EOF
        return 0
        ;;
      *)
        echo "Unknown option: $arg (use --help for usage)" >&2
        exit 2
        ;;
    esac
  done

  cmd_stop
  if [[ "$stop_only" -eq 1 ]]; then
    return 0
  fi

  if [[ "$force_build" -eq 1 || ! -s "$APP_ICON" || "${APP_HOME}/ops/release/FocalIcon.swift" -nt "$APP_ICON" ]]; then
    cmd_compile "$config"
  fi

  echo "[${APP_SLUG}start] Launching ${APP_BUNDLE}..."
  /usr/bin/open "$APP_BUNDLE"
  sleep 0.3
  local new_pids
  new_pids="$(find_running_pids)"
  if [[ -n "$new_pids" ]]; then
    echo "[${APP_SLUG}start] Started ${PROCESS_NAME} (PID: $(echo "$new_pids" | tr '\n' ' ' | sed 's/ *$//'))."
  else
    echo "[${APP_SLUG}start] Launch requested for ${APP_BUNDLE}."
  fi
}

cmd_build() {
  local config="debug"
  local no_open=0
  for arg in "$@"; do
    case "$arg" in
      -r|--release) config="release" ;;
      -d|--debug) config="debug" ;;
      --no-open) no_open=1 ;;
      -h|--help)
        echo "Usage: focalbuild [-r|--release] [-d|--debug] [--no-open]"
        return 0
        ;;
      *)
        echo "Unknown option: $arg" >&2
        exit 2
        ;;
    esac
  done

  cmd_lint
  cmd_stop
  cmd_compile "$config"
  if [[ "$no_open" -eq 0 ]]; then
    echo "[${APP_SLUG}build] Launching ${APP_BUNDLE}..."
    /usr/bin/open "$APP_BUNDLE"
  fi
}

cmd_clean() {
  APP_SLUG="${APP_SLUG}" APP_NAME="${APP_NAME}" PROCESS_NAME="${PROCESS_NAME}" \
    BUNDLE_ID="${BUNDLE_ID}" APP_HOME="${APP_HOME}" \
    bash "${SCRIPT_DIR}/app-clean.sh" "$@"
}

cmd_dashboard() {
  local pids state="STOPPED"
  pids="$(find_running_pids)"
  [[ -n "$pids" ]] && state="RUNNING (PID: $(echo "$pids" | tr '\n' ' ' | sed 's/ *$//'))"
  cat <<EOF
================================================================
  ${APP_NAME} (${APP_SLUG}) - Native macOS/iOS Task System
================================================================
  Status       : ${state}
  APP_HOME     : ${APP_HOME}
  APP_BUNDLE   : ${APP_BUNDLE}
  Build Mode   : macOS 15 CLT (Xcode-less) + Cloud XcodeGen CI
----------------------------------------------------------------
  Primary Commands:
    ${APP_SLUG}          Show status & command catalog
    ${APP_SLUG}build     Lint -> stop -> CLT compile -> launch ([-r|--release] [--no-open])
    ${APP_SLUG}start     Stop old -> build if missing -> launch ([-b|-r|-s])
    ${APP_SLUG}stop      Graceful quit + 3s SIGKILL fallback
    ${APP_SLUG}clean     Clean safe build caches + manual todo report (--dry-run)

  Extended Subcommands:
    ${APP_SLUG} status   Inspect live PID and bundle path
    ${APP_SLUG} lint     Run architecture lint gate
    ${APP_SLUG} test     Run Swift 6 core unit tests
    ${APP_SLUG} doctor   Verify macOS CLT, Swift, Python, xcodegen
================================================================
EOF
}

cmd_doctor() {
  echo "[${APP_SLUG} doctor] Checking macOS toolchain..."
  xcode-select -p
  swift --version
  python3 --version
  command -v xcodegen >/dev/null && xcodegen --version || echo "xcodegen: not installed (optional locally)"
}

INVOKED_AS="$(basename "$0")"
case "${INVOKED_AS}" in
  "${APP_SLUG}build") cmd_build "$@" ;;
  "${APP_SLUG}start") cmd_start "$@" ;;
  "${APP_SLUG}stop")  cmd_stop ;;
  "${APP_SLUG}clean") cmd_clean "$@" ;;
  *)
    SUBCMD="${1:-dashboard}"
    case "${SUBCMD}" in
      dashboard|status|help|-h|--help) cmd_dashboard ;;
      build)  shift || true; cmd_build "$@" ;;
      start)  shift || true; cmd_start "$@" ;;
      stop)   cmd_stop ;;
      clean)  shift || true; cmd_clean "$@" ;;
      lint)   cmd_lint ;;
      test)   swift test --package-path "${APP_HOME}/modules" ;;
      doctor) cmd_doctor ;;
      *)
        echo "Unknown command '${SUBCMD}'. Run '${APP_SLUG}' for available commands." >&2
        exit 2
        ;;
    esac
    ;;
esac
