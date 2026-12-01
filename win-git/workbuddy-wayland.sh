#!/usr/bin/env bash
set -euo pipefail

# 官方 ARM64 DEB 的 NewHome/chroot 启动入口；不再调用旧的 macOS DMG 移植版。
OFFICIAL_APP=/opt/WorkBuddy/workbuddy
RUNTIME_DIR="${WORKBUDDY_ELECTRON_RUNTIME_DIR:-$HOME/tools/workbuddy-electron}"
GPU_APP="$RUNTIME_DIR/current/electron"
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

gpu_runtime_valid() {
  [[ -x "$GPU_APP" && -f "$RUNTIME_DIR/current/.workbuddy-asar-sha256" ]] || return 1
  local expected actual
  expected=$(cat "$RUNTIME_DIR/current/.workbuddy-asar-sha256")
  actual=$(sha256sum /opt/WorkBuddy/resources/app.asar | awk '{print $1}')
  [[ "$actual" == "$expected" ]]
}

case "${WORKBUDDY_GPU_MODE:-auto}" in
  auto)
    if gpu_runtime_valid; then
      APP="$GPU_APP"
    else
      # 官方 DEB 更新后，在 GPU runtime 重建并验收前自动退回软件模式。
      echo 'WorkBuddy GPU runtime 未安装或与当前官方 DEB 不匹配，回退原版软件渲染。' >&2
      args+=(--disable-gpu)
    fi
    ;;
  hardware)
    gpu_runtime_valid || { echo 'GPU runtime 未通过校验：请运行 workbuddy-electron-gpu.sh --install' >&2; exit 1; }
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
