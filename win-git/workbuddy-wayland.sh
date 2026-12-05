#!/usr/bin/env bash
set -euo pipefail

# 保留历史入口名，只运行腾讯 DEB 自带的未修改程序。
# 不下载/重建/替换 Electron，也不指定任何 GPU 优化或禁用开关。
OFFICIAL_APP=/opt/WorkBuddy/workbuddy
RUNNER=/usr/bin/newhome-wayland-run

[[ -x "$OFFICIAL_APP" ]] || { echo "未安装官方 WorkBuddy：$OFFICIAL_APP" >&2; exit 1; }
[[ -x "$RUNNER" ]] || { echo "缺少 NewHome 会话运行器：$RUNNER" >&2; exit 1; }

# 仅复用现有桌面会话，保持此前已验证的 root chroot 启动约束。
# 不对 WorkBuddy 注入 Android SHM adapter 或诊断 preload。
export NEWHOME_WAYLAND_SHM_ALLOCATOR=0
export NEWHOME_WAYLAND_SHM_DIAGNOSTIC=0
args=()
if (( EUID == 0 )); then
  # 官方 Electron 拒绝以 root 启用 Chromium sandbox；沿用 chroot 启动参数。
  args+=(--no-sandbox)
fi
exec "$RUNNER" "$OFFICIAL_APP" "${args[@]}" "$@"
