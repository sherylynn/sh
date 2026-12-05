#!/usr/bin/env bash
set -euo pipefail
# Explicit opt-in; never rebuild the GPU runtime during launch or DEB upgrades.
RUNTIME="$HOME/tools/workbuddy-gpu/current/electron"
MANAGER=/usr/local/libexec/newhome-workbuddy-gpu/workbuddy-gpu-runtime.sh
RUNNER=/usr/bin/newhome-wayland-run
if [[ ! -x "$RUNTIME" ]] || ! "$MANAGER" --check-current; then
  echo '独立 GPU runtime 未安装或与官方 DEB 不匹配；请执行 bash ~/sh/win-git/workbuddy-gpu-runtime.sh --refresh，或使用 workbuddy-old。' >&2
  exit 1
fi
# A running official instance may consume an Electron single-instance launch.
# Avoid silently focusing it when the caller explicitly asked for the GPU runtime.
for exe in /proc/[0-9]*/exe; do
  if [[ "$(readlink "$exe" 2>/dev/null || :)" == /opt/WorkBuddy/workbuddy ]]; then
    echo '请先正常退出正在运行的官方 WorkBuddy，再执行 workbuddy-gpu。' >&2
    exit 1
  fi
done
export NEWHOME_WAYLAND_SHM_ALLOCATOR=0 NEWHOME_WAYLAND_SHM_DIAGNOSTIC=0
export MESA_LOADER_DRIVER_OVERRIDE="${MESA_LOADER_DRIVER_OVERRIDE:-kgsl}"
args=(--ozone-platform=wayland)
if (( EUID == 0 )); then args+=(--no-sandbox); fi
exec "$RUNNER" "$RUNTIME" "${args[@]}" "$@"
