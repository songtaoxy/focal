#!/usr/bin/env bash
set -euo pipefail

# Zero-Xcode macOS .app builder using Apple Command Line Tools (Swift 6 + MacOSX SDK).
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CONFIG_RAW="${1:-${CONFIGURATION:-debug}}"
CONFIG="$(printf '%s' "$CONFIG_RAW" | tr '[:upper:]' '[:lower:]')"

case "$CONFIG" in
  debug)
    SWIFT_OPT_FLAGS=(-Onone -g)
    ;;
  release)
    SWIFT_OPT_FLAGS=(-O -whole-module-optimization)
    ;;
  *)
    echo "Usage: $0 [debug|release]" >&2
    exit 1
    ;;
esac

SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx15.0"
BUILD_ROOT="${REPO_ROOT}/ops/.generated/clt-build/${CONFIG}"
MODULES_OUT="${BUILD_ROOT}/modules"
APP_DIR="${REPO_ROOT}/ops/.generated/FocalMac.app"
APP_MACOS_DIR="${APP_DIR}/Contents/MacOS"
APP_BIN="${APP_MACOS_DIR}/FocalMac"

if [ -z "${DONUT_ROOT:-}" ]; then
  if [ -d "${REPO_ROOT}/../donut/modules" ]; then
    DONUT_ROOT="$(cd "${REPO_ROOT}/../donut" && pwd)"
  elif [ -d "${REPO_ROOT}/../../../donut/modules" ]; then
    DONUT_ROOT="$(cd "${REPO_ROOT}/../../../donut" && pwd)"
  else
    echo "Error: Donut repository not found. Set DONUT_ROOT=/path/to/donut." >&2
    exit 1
  fi
fi

rm -rf "$BUILD_ROOT" "$APP_DIR"
mkdir -p "$MODULES_OUT" "$APP_MACOS_DIR"

collect_swift_sources() {
  local dir="$1"
  find "$dir" -type f -name '*.swift' | sort
}

CORE_SOURCES=()
while IFS= read -r line; do CORE_SOURCES+=("$line"); done < <(collect_swift_sources "${REPO_ROOT}/modules/core")
DESIGN_SOURCES=()
while IFS= read -r line; do DESIGN_SOURCES+=("$line"); done < <(collect_swift_sources "${REPO_ROOT}/modules/design")
DONUT_RUNTIME_SOURCES=()
while IFS= read -r line; do DONUT_RUNTIME_SOURCES+=("$line"); done < <(collect_swift_sources "${DONUT_ROOT}/modules/core/runtime/src")
DONUT_CONTEXT_SOURCES=()
while IFS= read -r line; do DONUT_CONTEXT_SOURCES+=("$line"); done < <(collect_swift_sources "${DONUT_ROOT}/modules/core/context/src")
DONUT_UI_SOURCES=()
while IFS= read -r line; do DONUT_UI_SOURCES+=("$line"); done < <(collect_swift_sources "${DONUT_ROOT}/modules/ui/components/src")
DONUT_KIT_SOURCES=()
while IFS= read -r line; do DONUT_KIT_SOURCES+=("$line"); done < <(collect_swift_sources "${DONUT_ROOT}/modules/ui/kit/src")
APP_SOURCES=()
while IFS= read -r line; do APP_SOURCES+=("$line"); done < <(collect_swift_sources "${REPO_ROOT}/modules/apps/shared")
while IFS= read -r line; do APP_SOURCES+=("$line"); done < <(collect_swift_sources "${REPO_ROOT}/modules/apps/mac")

if [ "${#CORE_SOURCES[@]}" -eq 0 ] || [ "${#DESIGN_SOURCES[@]}" -eq 0 ] || [ "${#APP_SOURCES[@]}" -eq 0 ] || [ "${#DONUT_KIT_SOURCES[@]}" -eq 0 ]; then
  echo "Error: missing Swift source files under modules/{core,design,apps} or DonutKit." >&2
  exit 1
fi

COMMON_FLAGS=(
  -swift-version 6
  -strict-concurrency=complete
  -sdk "$SDK_PATH"
  -target "$TARGET"
  "${SWIFT_OPT_FLAGS[@]}"
)

echo "[1/5] Building DonutKit static modules (${CONFIG}, ${TARGET})..."
swiftc "${COMMON_FLAGS[@]}" -parse-as-library -emit-library -static \
  -module-name DonutRuntime -emit-module -emit-module-path "${MODULES_OUT}/DonutRuntime.swiftmodule" \
  -o "${BUILD_ROOT}/libDonutRuntime.a" "${DONUT_RUNTIME_SOURCES[@]}"
swiftc "${COMMON_FLAGS[@]}" -parse-as-library -I "$MODULES_OUT" -emit-library -static \
  -module-name DonutContext -emit-module -emit-module-path "${MODULES_OUT}/DonutContext.swiftmodule" \
  -o "${BUILD_ROOT}/libDonutContext.a" "${DONUT_CONTEXT_SOURCES[@]}"
swiftc "${COMMON_FLAGS[@]}" -parse-as-library -I "$MODULES_OUT" -emit-library -static \
  -module-name DonutUI -emit-module -emit-module-path "${MODULES_OUT}/DonutUI.swiftmodule" \
  -o "${BUILD_ROOT}/libDonutUI.a" "${DONUT_UI_SOURCES[@]}"
swiftc "${COMMON_FLAGS[@]}" -parse-as-library -I "$MODULES_OUT" -emit-library -static \
  -module-name DonutKit -emit-module -emit-module-path "${MODULES_OUT}/DonutKit.swiftmodule" \
  -o "${BUILD_ROOT}/libDonutKit.a" "${DONUT_KIT_SOURCES[@]}"

echo "[2/5] Building FocalCore (${CONFIG}, ${TARGET})..."
swiftc \
  "${COMMON_FLAGS[@]}" \
  -parse-as-library \
  -emit-library -static \
  -module-name FocalCore \
  -emit-module \
  -emit-module-path "${MODULES_OUT}/FocalCore.swiftmodule" \
  -o "${BUILD_ROOT}/libFocalCore.a" \
  "${CORE_SOURCES[@]}"

echo "[3/5] Building FocalDesign (${CONFIG}, ${TARGET})..."
swiftc \
  "${COMMON_FLAGS[@]}" \
  -parse-as-library \
  -I "$MODULES_OUT" \
  -emit-library -static \
  -module-name FocalDesign \
  -emit-module \
  -emit-module-path "${MODULES_OUT}/FocalDesign.swiftmodule" \
  -o "${BUILD_ROOT}/libFocalDesign.a" \
  "${DESIGN_SOURCES[@]}"

echo "[4/5] Linking FocalMac executable..."
swiftc \
  "${COMMON_FLAGS[@]}" \
  -parse-as-library \
  -I "$MODULES_OUT" \
  -module-name FocalMac \
  -o "${BUILD_ROOT}/FocalMac" \
  "${APP_SOURCES[@]}" \
  "${BUILD_ROOT}/libDonutKit.a" \
  "${BUILD_ROOT}/libDonutUI.a" \
  "${BUILD_ROOT}/libDonutContext.a" \
  "${BUILD_ROOT}/libDonutRuntime.a" \
  "${BUILD_ROOT}/libFocalDesign.a" \
  "${BUILD_ROOT}/libFocalCore.a"
cp "${BUILD_ROOT}/FocalMac" "$APP_BIN"
chmod +x "$APP_BIN"

echo "[5/5] Assembling and ad-hoc signing FocalMac.app..."
mkdir -p "${APP_DIR}/Contents/Resources"
swift "${REPO_ROOT}/ops/release/FocalIcon.swift" "${BUILD_ROOT}/Focal.iconset"
iconutil -c icns "${BUILD_ROOT}/Focal.iconset" -o "${APP_DIR}/Contents/Resources/Focal.icns"
cat > "${APP_DIR}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>Focal</string>
  <key>CFBundleExecutable</key>
  <string>FocalMac</string>
  <key>CFBundleIconFile</key>
  <string>Focal.icns</string>
  <key>CFBundleIdentifier</key>
  <string>com.focal.app.FocalMac</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Focal</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>com.focal.app.deeplink</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>focal</string>
      </array>
    </dict>
  </array>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Focal 需要访问麦克风以支持语音快速捕获与端云混合转写。</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Focal 需要语音识别权限以在本地生成任务草稿原文。</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>Focal 桌面剪藏需要读取浏览器当前标签页的标题与网址。</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR" >/dev/null

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
  while IFS= read -r stale_path; do
    [ -n "$stale_path" ] && "$LSREGISTER" -u "$stale_path" >/dev/null 2>&1 || true
  done < <(
    "$LSREGISTER" -dump 2>/dev/null | python3 -c '
import os, re, sys
app_dir = os.path.realpath(sys.argv[1])
repo_root = os.path.realpath(sys.argv[2])
text = sys.stdin.read()
for m in re.finditer(r"^\s*path:\s+(.+?FocalMac\.app)(?:\s+\(0x[0-9a-f]+\))?\s*$", text, re.M):
    p = m.group(1).strip()
    if p == app_dir:
        continue
    if "/.worktrees/" in p or (p.startswith(repo_root + "/") and not os.path.exists(p)) or (not os.path.exists(p) and "FocalMac.app" in p):
        print(p)
' "$APP_DIR" "$REPO_ROOT"
  )
  case "$APP_DIR" in
    */.worktrees/*)
      echo "[lsregister] Skipping registration for worktree bundle: ${APP_DIR}"
      ;;
    *)
      "$LSREGISTER" -f "$APP_DIR" >/dev/null 2>&1 || true
      ;;
  esac
fi

echo "Built: ${APP_DIR}"
