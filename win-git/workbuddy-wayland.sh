#!/usr/bin/env bash
set -euo pipefail

# 保留历史入口名，只运行腾讯 DEB 自带的未修改程序。
# 不下载/重建/替换 Electron。Android KGSL 只禁用已复现花屏的 GPU compositing，
# 保留官方 GPU raster/WebGL 能力，不引入自建 Electron 或全 GPU 软件强制回退。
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

# 官方 Electron 5.11.8 在本机 Android KGSL / Adreno 830 下，GPU compositor
# 绘出文字/图标缺块与彩色多边形。仅禁用 GPU rasterization 虽让登录页正常，
# 但真实用户主页面仍花屏；只有关闭 GPU compositing 才通过真实主页面。
# 这不是 --disable-gpu：尽量保留官方 GPU raster / WebGL，原程序字节不变。
# 不强制 X11、不改变 NewHome/Firefox 的全局图形后端。
case "${WORKBUDDY_GPU_COMPOSITING_GUARD:-auto}" in
  auto) [[ -c /dev/kgsl-3d0 ]] && compositing_guard=1 || compositing_guard=0 ;;
  on)   compositing_guard=1 ;;
  off)  compositing_guard=0 ;;
  *) printf '%s\n' '无效 WORKBUDDY_GPU_COMPOSITING_GUARD：支持 auto/on/off' >&2; exit 2 ;;
esac
if [[ "$compositing_guard" == 1 ]]; then
  for arg in "$@"; do
    case "$arg" in
      --disable-gpu|--disable-gpu-compositing|--enable-gpu-compositing)
        compositing_guard=0
        break ;;
    esac
  done
  if [[ "$compositing_guard" == 1 ]]; then
    args+=(--disable-gpu-compositing)
  fi
fi
unset compositing_guard
exec "$RUNNER" "$OFFICIAL_APP" "${args[@]}" "$@"
