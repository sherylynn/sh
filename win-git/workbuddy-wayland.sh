#!/usr/bin/env bash
set -euo pipefail

# 保留历史入口名，只运行腾讯 DEB 自带的未修改程序。
# 不下载/重建/替换 Electron。Android KGSL 只禁用已复现花屏的 GPU rasterization，
# 保留硬件 GPU compositing / GL / WebGL2；不引入自建 Electron 或软件强制回退。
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

# 官方 Electron 在本机 Android KGSL / Adreno 830 驱动下，GPU rasterization
# 把文字/图标绘成缺块与彩色条带。只有这个 raster stage 有故障：在同一官方
# DEB、同一 XWayland 会话 A/B 中，禁用 raster 后 UI 清晰，而 GPU compositor、
# WebGL 与 OpenGL 仍由 Adreno 加速。绝不默认 --disable-gpu 或强制 X11。
# 不对其它 Linux GPU 做默认推断；显式传 Chromium 开关时尊重调用方。
case "${WORKBUDDY_RASTER_GUARD:-auto}" in
  auto) [[ -c /dev/kgsl-3d0 ]] && raster_guard=1 || raster_guard=0 ;;
  on)   raster_guard=1 ;;
  off)  raster_guard=0 ;;
  *) printf '%s\n' '无效 WORKBUDDY_RASTER_GUARD：支持 auto/on/off' >&2; exit 2 ;;
esac
if [[ "$raster_guard" == 1 ]]; then
  for arg in "$@"; do
    case "$arg" in
      --disable-gpu|--disable-gpu-compositing|--disable-gpu-rasterization|--enable-gpu-rasterization)
        raster_guard=0
        break ;;
    esac
  done
  if [[ "$raster_guard" == 1 ]]; then
    args+=(--disable-gpu-rasterization)
  fi
fi
unset raster_guard
exec "$RUNNER" "$OFFICIAL_APP" "${args[@]}" "$@"
