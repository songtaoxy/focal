#!/usr/bin/env bash
set -euo pipefail

APP_SLUG="${APP_SLUG:-focal}"
APP_NAME="${APP_NAME:-Focal}"
PROCESS_NAME="${PROCESS_NAME:-FocalMac}"
BUNDLE_ID="${BUNDLE_ID:-com.focal.app.FocalMac}"

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_HOME="${APP_HOME:-$(cd "${SCRIPT_DIR}/../.." && pwd)}"
GENERATED_DIR="${APP_HOME}/ops/.generated"

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run|-n)
      DRY_RUN=1
      ;;
    -h|--help)
      cat <<EOF
用法: ${APP_SLUG}clean [--dry-run|-n]

说明:
  安全清理 ${APP_SLUG} 仓内可清理的构建/生成/临时缓存目录，并输出：
    [1/2] 已清理 / 可清理项（路径、体积、清理项说明、影响）
    [2/2] 未清理 / 待处理 / 需手动处理项（原因/影响、手动处理命令）

选项:
  --dry-run, -n   仅预览将要清理的内容与手动待办，不执行实际删除
  -h, --help      显示帮助
EOF
      exit 0
      ;;
    *)
      echo "[error] 未知参数: $arg (支持 --dry-run / -n / --help)" >&2
      exit 2
      ;;
  esac
done

_color() {
  local code="$1" msg="$2"
  if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    printf '\033[%sm%s\033[0m\n' "$code" "$msg"
  else
    printf '%s\n' "$msg"
  fi
}

_size_of() {
  du -sh "$1" 2>/dev/null | awk '{print $1}' || echo "?"
}

_print_clean() {
  printf '  - [%s] %s (%s)\n    说明: %s\n    影响: %s\n' "$1" "$2" "$3" "$4" "$5"
}

_print_manual() {
  local tag="$1" path="$2" sz="$3" reason="$4" cmd="$5" is_alert="${6:-0}"
  if [[ "$is_alert" -eq 1 ]]; then
    _color 31 "  - [$tag] $path ($sz)"
  else
    printf '  - [%s] %s (%s)\n' "$tag" "$path" "$sz"
  fi
  printf '    原因/影响: %s\n    手动命令: %s\n' "$reason" "$cmd"
}

RUNNING_PIDS="$(pgrep -x "${PROCESS_NAME}" 2>/dev/null || true)"
IS_RUNNING=0
[[ -n "$RUNNING_PIDS" ]] && IS_RUNNING=1

MODE_LABEL="已执行清理"
[[ "$DRY_RUN" -eq 1 ]] && MODE_LABEL="dry-run 仅预览，未实际删除"

_color 1 "=== ${APP_SLUG} clean (${APP_HOME}) [${MODE_LABEL}] ==="
echo ""
_color 1 "=== [1/2] 已清理 / 可清理项 ==="

CLEAN_COUNT=0
SKIPPED_GEN=0

_handle() {
  local target="$1" desc="$2" impact="$3" is_runtime_sensitive="${4:-0}"
  [[ -e "$target" ]] || return 0
  if [[ "$is_runtime_sensitive" -eq 1 && "$IS_RUNNING" -eq 1 ]]; then
    SKIPPED_GEN=1
    return 0
  fi
  local sz
  sz="$(_size_of "$target")"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    _print_clean "预览清理" "$target" "$sz" "$desc" "$impact"
  else
    rm -rf "$target"
    _print_clean "已清理" "$target" "$sz" "$desc" "$impact"
  fi
  CLEAN_COUNT=$((CLEAN_COUNT + 1))
}

_handle "$GENERATED_DIR" "CLT 构建产物（FocalMac.app、clt-build）、图标资源与 XcodeGen 工程" "需重新执行 focalbuild 或 make -C ops generate" 1
_handle "$APP_HOME/modules/.build" "SwiftPM 测试构建缓存" "下次运行 make -C ops test-core 需重新编译" 0
_handle "$APP_HOME/.build" "仓内残留 SwiftPM 默认缓存目录" "下次 SwiftPM 操作需重新编译依赖" 0
_handle "$APP_HOME/build" "仓内构建中间目录" "下次构建需重新生成" 0
_handle "$APP_HOME/dist" "仓内分发产物目录" "需重新打包才能分发" 0
_handle "$APP_HOME/tools/lint/__pycache__" "Python 字节码缓存" "无副作用，下次运行自动重建" 0

(( CLEAN_COUNT > 0 )) || echo "  （当前无可自动清理项）"

echo ""
_color 1 "=== [2/2] 未清理 / 待处理 / 需手动处理项 ==="

MANUAL_COUNT=0
if [[ "$IS_RUNNING" -eq 1 ]]; then
  pid_line="$(echo "$RUNNING_PIDS" | tr '\n' ' ' | sed 's/ *$//')"
  reason="进程仍在运行；已跳过 ops/.generated 清理以免影响运行态"
  [[ "$SKIPPED_GEN" -eq 0 ]] && reason="进程仍在运行；如需彻底清理请先停止进程"
  _print_manual "待处理/运行中" "${PROCESS_NAME} (PID: ${pid_line})" "running" \
    "$reason" "${APP_SLUG}stop && ${APP_SLUG}clean" 1
  MANUAL_COUNT=$((MANUAL_COUNT + 1))
fi

shopt -s nullglob
for ext in "$HOME/.cache/${APP_SLUG}" "$HOME/.cache/${APP_SLUG}-"*; do
  [[ -e "$ext" ]] || continue
  _print_manual "仓外共享缓存" "$ext" "$(_size_of "$ext")" \
    "跨分支/多任务共享；自动清理会导致全量重编" "确认无任务使用后手动执行: rm -rf \"$ext\""
  MANUAL_COUNT=$((MANUAL_COUNT + 1))
done
for dd in "$HOME/Library/Developer/Xcode/DerivedData/${APP_NAME}-"* "$HOME/Library/Developer/Xcode/DerivedData/${APP_SLUG}-"*; do
  [[ -e "$dd" ]] || continue
  _print_manual "Xcode缓存" "$dd" "$(_size_of "$dd")" \
    "系统级 DerivedData 缓存，删除后 Xcode 需重新索引" "rm -rf \"$dd\""
  MANUAL_COUNT=$((MANUAL_COUNT + 1))
done
for pref in "$HOME/Library/Preferences/com.focal."*.plist; do
  [[ -e "$pref" ]] || continue
  _print_manual "系统偏好" "$pref" "$(_size_of "$pref")" \
    "应用偏好设置；删除将重置本地设置" "rm -f \"$pref\""
  MANUAL_COUNT=$((MANUAL_COUNT + 1))
done
shopt -u nullglob

if [[ -d "$APP_HOME/.worktrees" ]]; then
  wt_count=0
  wt_list=""
  for wt in "$APP_HOME/.worktrees"/*; do
    [[ -d "$wt" ]] || continue
    wt_count=$((wt_count + 1))
    wt_list+="$(basename "$wt") "
  done
  if [[ "$wt_count" -gt 0 ]]; then
    _print_manual "Git工作树" "$APP_HOME/.worktrees (${wt_count}个)" "$(_size_of "$APP_HOME/.worktrees")" \
      "可能包含未提交/未合入分支 (${wt_list% })，禁止盲删" "git -C \"$APP_HOME\" worktree list"
    MANUAL_COUNT=$((MANUAL_COUNT + 1))
  fi
fi

if [[ -d "$HOME/.cache" ]]; then
  total_kb="$(du -sk "$HOME/.cache" 2>/dev/null | awk '{print $1}')"
  total_sz="$(_size_of "$HOME/.cache")"
  if [[ "${total_kb:-0}" -ge 5242880 ]]; then
    _print_manual "全局缓存告警" "$HOME/.cache" "$total_sz" \
      "跨项目共享缓存总量已 >= 5G；禁止自动盲删" "du -sh ~/.cache/* 2>/dev/null | sort -hr | head -n 15" 1
  else
    _print_manual "跨项目缓存" "$HOME/.cache" "$total_sz" \
      "未超 5G 阈值，正常保留" "du -sh ~/.cache/* 2>/dev/null | sort -hr | head -n 15"
  fi
  MANUAL_COUNT=$((MANUAL_COUNT + 1))
fi

(( MANUAL_COUNT > 0 )) || echo "  （当前无未清理 / 待手动处理项）"
