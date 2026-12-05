#!/usr/bin/env bash
set -euo pipefail
# Explicit original Tencent binary, forced software rendering; no GPU runtime.
OFFICIAL=/opt/WorkBuddy/workbuddy
RUNNER=/usr/bin/newhome-wayland-run
[[ -x "$OFFICIAL" && -x "$RUNNER" ]] || { echo '官方 WorkBuddy 或 NewHome 会话入口缺失' >&2; exit 1; }
# WorkBuddy shares a single-instance/profile lock. Do not silently focus the
# existing guarded official instance when a software-only launch was requested.
for exe in /proc/[0-9]*/exe; do
  case "$(readlink "$exe" 2>/dev/null || :)" in
    /opt/WorkBuddy/workbuddy|"$HOME/tools/workbuddy-gpu/current/"*)
      echo '请先正常退出当前 WorkBuddy，再执行 workbuddy-old 切换到纯软件渲染。' >&2
      exit 1 ;;
  esac
done
export NEWHOME_WAYLAND_SHM_ALLOCATOR=0 NEWHOME_WAYLAND_SHM_DIAGNOSTIC=0
args=(--disable-gpu --disable-gpu-compositing)
if (( EUID == 0 )); then args+=(--no-sandbox); fi
exec "$RUNNER" "$OFFICIAL" "${args[@]}" "$@"
