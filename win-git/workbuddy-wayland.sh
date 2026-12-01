#!/usr/bin/env bash
set -euo pipefail

# 官方 ARM64 DEB 的 NewHome/chroot 启动入口；不再调用旧的 macOS DMG 移植版。
OFFICIAL_APP=/opt/WorkBuddy/workbuddy
RUNTIME_DIR="${WORKBUDDY_ELECTRON_RUNTIME_DIR:-$HOME/tools/workbuddy-electron}"
GPU_APP="$RUNTIME_DIR/current/electron"
GPU_INSTALLER="${WORKBUDDY_GPU_INSTALLER:-/usr/local/libexec/newhome-workbuddy/workbuddy-electron-gpu.sh}"
APP="$OFFICIAL_APP"
RUNNER=/usr/bin/newhome-wayland-run

[[ -x "$OFFICIAL_APP" ]] || { echo "未安装官方 WorkBuddy：$OFFICIAL_APP" >&2; exit 1; }
[[ -x "$RUNNER" ]] || { echo "缺少 NewHome Wayland 会话运行器：$RUNNER" >&2; exit 1; }

# 复用已存在的 Wayland socket，绝不新建 compositor、Xorg 或图形会话。
export WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-/run/newhome-compositor/wayland-0}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/newhome-runtime-$(id -u)}"
export XDG_SESSION_TYPE=wayland
export MESA_LOADER_DRIVER_OVERRIDE="${MESA_LOADER_DRIVER_OVERRIDE:-kgsl}"
export ELECTRON_OZONE_PLATFORM_HINT=wayland

# 主桌面图形会话目前禁用了这条 Android SHM 预加载路径；沿用相同的 owner。
export NEWHOME_WAYLAND_SHM_ALLOCATOR=0

args=(--ozone-platform=wayland)
if (( EUID == 0 )); then
  # 在 root chroot 下，官方 Chromium sandbox 无法直接用于当前会话。
  args+=(--no-sandbox)
fi

ensure_gpu_runtime() {
  [[ -x "$GPU_INSTALLER" ]] || {
    echo "WorkBuddy GPU 管理器未安装：$GPU_INSTALLER；可执行 ~/sh/win-git/workbuddy-official.sh --setup" >&2
    return 1
  }
  if ! "$GPU_INSTALLER" --check-current; then
    # In normal launches this only runs after an official DEB version/content
    # change. The installer takes an exclusive lock, builds to staging and
    # promotes only after a *real* WorkBuddy+Adreno GUI smoke test.
    echo 'WorkBuddy: 官方应用版本变化，先重建并验证 NewHome GPU 运行时。' >&2
    "$GPU_INSTALLER" --ensure || {
      echo 'WorkBuddy GPU 兼容层更新失败；不会暗中运行旧版软件渲染。如需应急启动：WORKBUDDY_GPU_MODE=software workbuddy' >&2
      return 1
    }
  fi
  "$GPU_INSTALLER" --check-current || {
    echo 'WorkBuddy GPU 版本校验失败；拒绝执行不匹配的运行时。' >&2
    return 1
  }
}

case "${WORKBUDDY_GPU_MODE:-auto}" in
  auto|hardware)
    ensure_gpu_runtime || exit 1
    APP="$GPU_APP"
    ;;
  software)
    # 完整保留官方 DEB Electron 37 软件回退；无需改变已安装软件包。
    args+=(--disable-gpu)
    ;;
  kgsl-experimental)
    # 实验：Mesa 的线性 DMA-BUF opt-in 已合入上游，但本机仍可能出现
    # gbm_bo_get_fd(ENOENT)、GPU context lost 并回退 SwiftShader。
    export FD_KGSL_ENABLE_DMABUF=1
    if [[ -f /usr/share/vulkan/icd.d/freedreno_icd.aarch64.json ]]; then
      export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/freedreno_icd.aarch64.json
    fi
    args+=(--use-gl=angle --use-angle=vulkan --enable-features=UseOzonePlatform,Vulkan)
    ;;
  *)
    echo "无效的 WORKBUDDY_GPU_MODE；支持 auto（默认）、hardware、software、kgsl-experimental" >&2
    exit 2
    ;;
esac

if [[ -n "${WORKBUDDY_CDP_PORT:-}" ]]; then
  [[ "$WORKBUDDY_CDP_PORT" =~ ^[0-9]+$ ]] || { echo 'WORKBUDDY_CDP_PORT 必须是数字' >&2; exit 2; }
  args+=("--remote-debugging-port=$WORKBUDDY_CDP_PORT")
fi

exec "$RUNNER" "$APP" "${args[@]}" "$@"
