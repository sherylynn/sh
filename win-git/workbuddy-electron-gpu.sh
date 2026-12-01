#!/usr/bin/env bash
set -Eeuo pipefail

# Electron/Chromium is a single versioned runtime. Replace the *entire* runtime
# (not individual Chromium .so files) while retaining Tencent's original app
# and native assets. A failed GPU/UI smoke test never replaces the working copy.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ELECTRON_VERSION=45.5.0
ELECTRON_SHA256=f2bd21b4167dbf0d27968347127afa6703161fdb513b1f3c61da5de9289cac0a
ELECTRON_ARCHIVE="electron-v${ELECTRON_VERSION}-linux-arm64.zip"
ELECTRON_URL="https://npmmirror.com/mirrors/electron/v${ELECTRON_VERSION}/${ELECTRON_ARCHIVE}"
CACHE_DIR="${WORKBUDDY_ELECTRON_CACHE:-$HOME/tools/cache/workbuddy-electron-ab}"
INSTALL_DIR="${WORKBUDDY_ELECTRON_RUNTIME_DIR:-$HOME/tools/workbuddy-electron}"
WORKBUDDY_RESOURCES=/opt/WorkBuddy/resources

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*" >&2; }

get_package_version() {
  dpkg-query -W -f='${Version}' workbuddy 2>/dev/null
}

runtime_is_current() {
  local version asar_hash
  [[ -x "$INSTALL_DIR/current/electron" ]] || return 1
  [[ -r "$INSTALL_DIR/current/.workbuddy-asar-sha256" &&
     -r "$INSTALL_DIR/current/.workbuddy-package-version" &&
     -r "$INSTALL_DIR/current/.electron-version" ]] || return 1
  [[ "$(cat "$INSTALL_DIR/current/.electron-version")" == "$ELECTRON_VERSION" ]] || return 1
  version="$(get_package_version)" || return 1
  [[ -n "$version" && "$(cat "$INSTALL_DIR/current/.workbuddy-package-version")" == "$version" ]] || return 1
  [[ -r "$WORKBUDDY_RESOURCES/app.asar" ]] || return 1
  asar_hash=$(sha256sum "$WORKBUDDY_RESOURCES/app.asar" | awk '{print $1}')
  [[ "$asar_hash" == "$(cat "$INSTALL_DIR/current/.workbuddy-asar-sha256")" ]]
}

resolve_node() {
  command -v node >/dev/null 2>&1 && return 0
  # XFCE's service session has only /usr/bin in PATH even when an interactive
  # shell sourced allToolsrc. Locate the already-installed user Node without
  # relying on an alias or a login shell.
  local candidate
  for candidate in "$HOME"/tools/node/node-v*-linux-arm64/bin/node; do
    if [[ -x "$candidate" ]]; then
      export PATH="$(dirname "$candidate"):$PATH"
      return 0
    fi
  done
  return 1
}

require_platform() {
  [[ "$(uname -m)" == aarch64 ]] || die '仅支持 aarch64'
  [[ -r "$WORKBUDDY_RESOURCES/app.asar" ]] || die '请先安装官方 WorkBuddy ARM64 DEB'
  resolve_node || die '找不到 Node.js；检查 ~/tools/node 或 toolsRC'
  for program in sha256sum unzip curl node setsid flock; do
    command -v "$program" >/dev/null 2>&1 || die "缺少工具：$program"
  done
  local node_major
  node_major=$(node -p 'Number(process.versions.node.split(".")[0])')
  (( node_major >= 22 )) || die 'GPU 实测需要 Node.js >= 22 的 WebSocket/CDP'
}

verify_electron_archive() {
  local archive="$1" actual
  actual=$(sha256sum "$archive" | awk '{print $1}')
  [[ "$actual" == "$ELECTRON_SHA256" ]] || die "Electron SHA-256 校验失败：$actual"
  info "Electron ${ELECTRON_VERSION} SHA-256 已匹配官方发布校验值"
}

download_archive() {
  mkdir -p "$CACHE_DIR"
  local archive="$CACHE_DIR/$ELECTRON_ARCHIVE"
  if [[ ! -s "$archive" ]]; then
    info "下载 Electron $ELECTRON_VERSION ARM64"
    if command -v aria2c >/dev/null 2>&1; then
      aria2c --check-certificate=true --max-connection-per-server=6 --split=6 \
        --min-split-size=8M --continue=true --file-allocation=none \
        --dir="$CACHE_DIR" --out="$ELECTRON_ARCHIVE" "$ELECTRON_URL" >&2
    else
      curl -fL --retry 4 --retry-all-errors -o "$archive" "$ELECTRON_URL" >&2
    fi
  fi
  verify_electron_archive "$archive"
  printf '%s\n' "$archive"
}

get_desktop_env() {
  # Reuse the XFCE session's DBus. Never start another compositor or overwrite
  # the user's live session just to validate an application runtime.
  local pid
  pid="$(pgrep -x xfce4-panel | head -1 || true)"
  if [[ -n "$pid" && -r "/proc/$pid/environ" ]]; then
    local bus
    bus=$(tr '\0' '\n' <"/proc/$pid/environ" | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p' | head -1)
    [[ -z "$bus" ]] || export DBUS_SESSION_BUS_ADDRESS="$bus"
  fi
  export WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-/run/newhome-compositor/wayland-0}"
  export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/newhome-runtime-$(id -u)}"
  if [[ "$WAYLAND_DISPLAY" != /* ]]; then
    WAYLAND_DISPLAY="$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
    export WAYLAND_DISPLAY
  fi
  export DISPLAY="${DISPLAY:-:0}"
  export MESA_LOADER_DRIVER_OVERRIDE=kgsl
  export NEWHOME_WAYLAND_SHM_ALLOCATOR=0
  [[ -S "$WAYLAND_DISPLAY" ]] || die "NewHome Wayland socket 不可用：$WAYLAND_DISPLAY"
}

smoke_test() {
  local stage="$1"
  get_desktop_env
  local testhome="$INSTALL_DIR/.test-home-$$"
  local log="$INSTALL_DIR/gpu-smoke.log"
  local evidence="$INSTALL_DIR/gpu-smoke.json"
  local port="${WORKBUDDY_ELECTRON_PROBE_PORT:-9455}"
  [[ "$port" =~ ^[0-9]{4,5}$ ]] || die 'GPU probe port 必须是四至五位端口号'
  if curl -fsS --max-time 1 "http://127.0.0.1:$port/json/version" >/dev/null 2>&1; then
    die "GPU probe port $port 已占用；拒绝误读其他程序的验证结果"
  fi
  mkdir -p "$testhome"
  info "隔离 WorkBuddy GPU/GUI 验收，日志：$log"
  # Run in a private process group: cleanup cannot affect the user's ordinary WorkBuddy.
  setsid env HOME="$testhome" /usr/bin/newhome-wayland-run "$stage/electron" \
    --no-sandbox --ozone-platform=wayland --remote-debugging-port="$port" \
    --user-data-dir="$testhome/profile" >"$log" 2>&1 </dev/null &
  local child_pid=$!
  local result=0
  node "$SCRIPT_DIR/workbuddy-electron-gpu-check.cjs" "$port" >"$evidence" || result=$?
  # Leave this PID group untouched if it has exited already; -PID only targets
  # the private group from setsid and cannot terminate the live XFCE session.
  if kill -0 "$child_pid" 2>/dev/null; then
    kill -TERM -- "-$child_pid" 2>/dev/null || kill -TERM "$child_pid" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "$child_pid" 2>/dev/null || break
      sleep 0.3
    done
    if kill -0 "$child_pid" 2>/dev/null; then
      kill -KILL -- "-$child_pid" 2>/dev/null || kill -KILL "$child_pid" 2>/dev/null || true
    fi
  fi
  wait "$child_pid" 2>/dev/null || true
  if (( result != 0 )); then
    tail -40 "$log" >&2 || true
    die "GPU/GUI 验收失败；保留官方 WorkBuddy 软件兼容模式。参见 $log"
  fi
  cat "$evidence"
  info 'GPU = Adreno 830、GPU 合成 enabled、WorkBuddy UI ready、GPU crash 0：全部通过'
  # Keep the isolated HOME for log comparison only when explicitly requested.
  if [[ "${WORKBUDDY_KEEP_TEST_PROFILE:-0}" != 1 ]]; then rm -rf -- "$testhome"; fi
}

build_runtime() {
  require_platform
  mkdir -p "$INSTALL_DIR"
  local archive stage source_sha new_sha entry source_version
  archive=$(download_archive)
  source_sha=$(sha256sum "$WORKBUDDY_RESOURCES/app.asar" | awk '{print $1}')
  source_version=$(get_package_version)
  [[ -n "$source_version" ]] || die 'WorkBuddy 官方 DEB 未正确安装'
  stage=$(mktemp -d "$INSTALL_DIR/.stage-XXXXXX")
  trap '[[ -z "${stage:-}" || ! -d "$stage" ]] || rm -rf -- "$stage"' EXIT
  info "解压官方 Electron ${ELECTRON_VERSION} 至隔离 staging"
  unzip -q "$archive" -d "$stage"
  info '复制官方 WorkBuddy 应用及 ARM64 原生模块，不修改 /opt/WorkBuddy'
  for entry in "$WORKBUDDY_RESOURCES"/*; do
    # Electron 45 must retain its own default app, not Electron 37's.
    [[ "${entry##*/}" == default_app.asar ]] && continue
    cp -a --reflink=auto "$entry" "$stage/resources/"
  done
  [[ -f "$stage/resources/app.asar" && ! -L "$stage/resources/app.asar" ]] || die 'app.asar 必须是真实文件，不能是符号链接'
  [[ -d "$stage/resources/app.asar.unpacked" ]] || die '缺少官方 unpacked native assets'
  new_sha=$(sha256sum "$stage/resources/app.asar" | awk '{print $1}')
  [[ "$source_sha" == "$new_sha" ]] || die '复制前后的官方 app.asar 不一致'
  printf '%s\n' "$source_sha" > "$stage/.workbuddy-asar-sha256"
  printf '%s\n' "$source_version" > "$stage/.workbuddy-package-version"
  printf '%s\n' "$ELECTRON_VERSION" > "$stage/.electron-version"
  printf '%s\n' "$ELECTRON_SHA256" > "$stage/.electron-archive-sha256"
  [[ "$(ELECTRON_RUN_AS_NODE=1 "$stage/electron" -p 'process.versions.electron')" == "$ELECTRON_VERSION" ]] || die 'Electron 版本不匹配'
  smoke_test "$stage"
  # APT or the official updater may replace the DEB while this long-running
  # test is in progress. Never promote assets from a no-longer-current source.
  [[ "$(get_package_version)" == "$source_version" &&
     "$(sha256sum "$WORKBUDDY_RESOURCES/app.asar" | awk '{print $1}')" == "$source_sha" ]] ||
    die '官方 WorkBuddy 在 GPU 兼容测试期间更新，请重新运行安装器'
  # Safe promotion after passing real GPU/UI verification. Never remove the
  # previously working runtime before the new one is fully staged and tested.
  if [[ -d "$INSTALL_DIR/previous" ]]; then
    mv "$INSTALL_DIR/previous" "$INSTALL_DIR/previous-$(date +%s)"
  fi
  if [[ -d "$INSTALL_DIR/current" ]]; then
    mv "$INSTALL_DIR/current" "$INSTALL_DIR/previous"
  fi
  mv "$stage" "$INSTALL_DIR/current"
  stage=''
  info "已部署 NewHome WorkBuddy Electron ${ELECTRON_VERSION} GPU 运行时：$INSTALL_DIR/current"
}

with_upgrade_lock() {
  require_platform
  mkdir -p "$INSTALL_DIR"
  exec 9>"$INSTALL_DIR/.upgrade.lock"
  flock -w 300 9 || die '另一个 WorkBuddy GPU 升级过程尚未结束'
  if [[ "$1" == ensure ]] && runtime_is_current; then
    return 0
  fi
  if [[ "$1" == ensure ]]; then
    info '检测到官方 WorkBuddy 版本变化或 GPU runtime 未准备好；自动更新并实测 GPU 运行时'
  fi
  build_runtime
  runtime_is_current || die 'GPU runtime 更新后未通过官方 DEB 版本校验'
}

case "${1:---help}" in
  --install) with_upgrade_lock install ;;
  --ensure) with_upgrade_lock ensure ;;
  --check-current) runtime_is_current ;;
  --diagnose)
    printf 'Official DEB: '; dpkg-query -W -f='${Version} ${Architecture}\n' workbuddy
    printf 'Runtime: %s\n' "$INSTALL_DIR/current"
    [[ ! -f "$INSTALL_DIR/current/.electron-version" ]] || cat "$INSTALL_DIR/current/.electron-version"
    [[ ! -f "$INSTALL_DIR/gpu-smoke.json" ]] || cat "$INSTALL_DIR/gpu-smoke.json"
    ;;
  --help|-h)
    cat <<'EOF'
WorkBuddy 官方 ARM64 应用 + Electron 45.5.0 (Chromium 156) GPU 兼容运行时：
  --install   校验 Electron 官方 SHA-256、隔离替换 Electron 运行时；
              用独立 profile 实测 Adreno GPU + WorkBuddy 页面成功才发布
  --ensure  只在官方 WorkBuddy 的包版本/应用 SHA 变化时自动重建、校验并启用
  --check-current  检查当前 Electron runtime 是否与官方包一致（不修改）
  --diagnose  查看当前已验证 GPU runtime

数据和官方 DEB 保持原样；不执行老移植脚本，不修改 NewHome 合成器。
EOF
    ;;
  *) die "未知参数：$1" ;;
esac
