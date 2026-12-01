#!/usr/bin/env bash
set -euo pipefail

# 从腾讯官方 Linux ARM64 通道安装/更新 WorkBuddy，替代 Mac DMG 移植版。
# 不清理 ~/.workbuddy、~/.config/WorkBuddy 等用户数据。
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UPDATE_API='https://copilot.tencent.com/v2/update?platform=workbuddy-linux-arm64-deb'
CACHE_DIR="${WORKBUDDY_OFFICIAL_CACHE:-$HOME/tools/cache/workbuddy-official}"
LAUNCHER=/usr/local/bin/workbuddy-wayland
GPU_TOOLS=/usr/local/libexec/newhome-workbuddy
LEGACY_DIR="$HOME/tools/workbuddy-desktop"

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*" >&2; }

require_platform() {
  [[ "$(uname -m)" == aarch64 ]] || die '仅支持 Linux ARM64 (aarch64)'
  [[ -r /etc/os-release ]] || die '缺少发行版信息'
  # Debian 13 chroot 已经实机验收；其他系统不擅自替换发行版软件。
  . /etc/os-release
  [[ "${ID:-}" == debian && "${VERSION_CODENAME:-}" == trixie ]] ||
    die '此脚本目前仅在 Debian 13 (trixie) chroot 验收'
  (( EUID == 0 )) || die '安装 DEB 与运行时启动器需要 root'
}

fetch_official_deb() {
  mkdir -p "$CACHE_DIR"
  local metadata url checksum file actual
  metadata=$(curl -fsSL --retry 3 --retry-all-errors "$UPDATE_API") || die '官方更新接口不可达'
  readarray -t parsed < <(python3 -c '
import json,sys
x=json.loads(sys.stdin.read())
print(x.get("url", ""))
print(x.get("sha256hash", ""))
' <<< "$metadata")
  url="${parsed[0]:-}"
  checksum="${parsed[1]:-}"
  [[ "$url" == https://download.codebuddy.cn/workbuddy/saas/linux-arm64-deb/WorkBuddy-linux-arm64-deb-*.deb ]] ||
    die "官方接口的下载地址不符合预期：$url"
  [[ "$checksum" =~ ^[0-9a-fA-F]{64}$ ]] || die '官方更新接口缺少有效 SHA-256'
  file="$CACHE_DIR/${url##*/}"
  if [[ ! -f "$file" ]]; then
    info "下载官方 WorkBuddy Linux ARM64：${file##*/}"
    if command -v aria2c >/dev/null 2>&1; then
      aria2c --check-certificate=true --max-connection-per-server=8 --split=8 \
        --min-split-size=8M --continue=true --file-allocation=none \
        --dir="$CACHE_DIR" --out="${file##*/}" "$url" >&2
    else
      curl -fL --retry 4 --retry-all-errors -o "$file" "$url" >&2
    fi
  fi
  actual=$(sha256sum "$file" | awk '{print $1}')
  [[ "$actual" == "$checksum" ]] || die "SHA-256 不匹配：$actual != $checksum"
  [[ "$(dpkg-deb -f "$file" Package)" == workbuddy ]] || die 'DEB 不是 workbuddy 包'
  [[ "$(dpkg-deb -f "$file" Architecture)" == arm64 ]] || die 'DEB 不是 ARM64 架构'
  info "已校验官方 DEB：$(dpkg-deb -f "$file" Version) SHA256=$actual"
  printf '%s\n' "$file"
}

configure_launcher() {
  [[ -x /opt/WorkBuddy/workbuddy ]] || die '官方 WorkBuddy 未安装'
  install -d -m 0755 "$GPU_TOOLS"
  install -m 0755 "$SCRIPT_DIR/workbuddy-electron-gpu.sh" "$GPU_TOOLS/workbuddy-electron-gpu.sh"
  install -m 0755 "$SCRIPT_DIR/workbuddy-electron-gpu-check.cjs" "$GPU_TOOLS/workbuddy-electron-gpu-check.cjs"
  install -m 0755 "$SCRIPT_DIR/workbuddy-wayland.sh" "$LAUNCHER"
  # Standard Linux PATH prefers /usr/local/bin over /usr/bin. Keep a durable
  # native command even if a later official DEB re-registers alternatives.
  ln -sfn workbuddy-wayland /usr/local/bin/workbuddy

  # 官方 DEB 使用 Debian alternatives 管理 /usr/bin/workbuddy。
  # 保留原版作为低优先级可选项；在 auto 模式下，普通 CLI 也优先走
  # NewHome Wayland/GPU wrapper。显式手动选择的 alternative 不覆盖。
  if command -v update-alternatives >/dev/null 2>&1; then
    update-alternatives --install /usr/bin/workbuddy workbuddy "$LAUNCHER" 150
  fi

  # 局部桌面覆盖只改启动命令；图标、WMClass 与上游包保持一致。
  local official_desktop=/usr/share/applications/workbuddy.desktop
  local user_desktop="$HOME/.local/share/applications/workbuddy.desktop"
  [[ -f "$official_desktop" ]] || die '官方包没有 desktop entry'
  mkdir -p "${user_desktop%/*}"
  if [[ -f "$user_desktop" ]] && grep -Fq "$LEGACY_DIR" "$user_desktop"; then
    cp -a "$user_desktop" "$HOME/tools/cache/workbuddy-official/legacy-desktop-entry.bak"
  fi
  cp "$official_desktop" "$user_desktop"
  sed -i 's@^Exec=.*@Exec=/usr/local/bin/workbuddy-wayland %U@' "$user_desktop"
  if command -v desktop-file-validate >/dev/null 2>&1; then
    desktop-file-validate "$user_desktop" 2>&1 || die '官方 desktop entry 校验失败'
  fi

  # 统一注册到 toolsRC/allToolsrc。保留原用户数据，不沿用旧的 DMG 移植命令。
  # toolsinit.sh 的历史变量使用不符合 nounset；仅在加载期间关闭它。
  set +u
  PREFIX="${PREFIX:-}"
  TMPDIR="${TMPDIR:-}"
  . "$SCRIPT_DIR/toolsinit.sh"
  set -u
  local rcfile
  rcfile="$(toolsRC workbuddyrc)"
  cat > "$rcfile" <<'EOF'
# 官方 WorkBuddy ARM64 DEB / NewHome Wayland
alias workbuddy='/usr/local/bin/workbuddy-wayland'
alias workbuddy-data='/usr/local/bin/workbuddy-wayland'
EOF
  info "启动器：/usr/local/bin/workbuddy → $LAUNCHER，desktop：$user_desktop，rc：$rcfile"
}

cleanup_legacy() {
  [[ -x /opt/WorkBuddy/workbuddy ]] || die '官方程序尚未安装，拒绝删除旧版'
  [[ -x "$LAUNCHER" ]] || die '官方 Wayland 启动器尚未部署，拒绝删除旧版'
  if [[ -d "$LEGACY_DIR" ]]; then
    local backup="$HOME/tools/cache/workbuddy-official/legacy-config-backup"
    mkdir -p "$backup"
    for file in .workbuddy-version app/start.sh app/electron-flags.conf; do
      if [[ -f "$LEGACY_DIR/$file" ]]; then
        mkdir -p "$backup/$(dirname "$file")"
        cp -a "$LEGACY_DIR/$file" "$backup/$file"
      fi
    done
    info "清理旧移植程序：$LEGACY_DIR（配置备份在 $backup）"
    rm -rf -- "$LEGACY_DIR"
  fi
  # 旧移植脚本自己的 Electron ZIP 缓存，不属于官方包或账号资料。
  if [[ -d "$HOME/.cache/workbuddy-desktop" ]]; then
    info '清理旧移植版 Electron 构建缓存'
    rm -rf -- "$HOME/.cache/workbuddy-desktop"
  fi
  info '已保留 ~/.workbuddy、~/.config/WorkBuddy 和 ~/tools/workbuddy-desktop-data'
}

case "${1:---help}" in
  --install|--update)
    require_platform
    deb="$(fetch_official_deb)"
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$deb"
    "$SCRIPT_DIR/workbuddy-electron-gpu.sh" --install
    configure_launcher
    ;;
  --gpu-runtime-install)
    require_platform
    "$SCRIPT_DIR/workbuddy-electron-gpu.sh" --install
    configure_launcher
    ;;
  --setup)
    require_platform
    configure_launcher
    ;;
  --cleanup-legacy)
    require_platform
    cleanup_legacy
    ;;
  --diagnose)
    dpkg-query -W -f='${Package} ${Version} ${Architecture} ${Status}\n' workbuddy
    printf 'Official executable: %s\n' /opt/WorkBuddy/workbuddy
    printf 'Default workbuddy executable: %s\n' "$(readlink -f /usr/bin/workbuddy)"
    printf 'Wayland socket: %s\n' "${WAYLAND_DISPLAY:-/run/newhome-compositor/wayland-0}"
    "$SCRIPT_DIR/workbuddy-electron-gpu.sh" --diagnose
    printf 'WorkBuddy GPU mode default: auto (verified runtime or software fallback)\n'
    ;;
  --help|-h)
    cat <<'EOF'
官方 WorkBuddy ARM64 DEB：
  --install          安装最新官方 ARM64 DEB、GPU Electron 运行时与 Wayland 启动器
  --update           官方 DEB 更新后重新构建 GPU 运行时，实测成功才替换
  --gpu-runtime-install 仅为现有官方 DEB 安装并实测 Electron 45 GPU 运行时
  --setup            部署持久 GPU 升级器、workbuddy 命令、桌面入口和 toolsRC（不下载）
  --cleanup-legacy   备份旧移植版启动配置，再删除 ~/tools/workbuddy-desktop
  --diagnose         查看官方包、Wayland 基础状态

桌面/终端直接执行 workbuddy。默认 auto，与 hardware 一样使用 GPU；
官方 DEB 更新后自动重建并验证匹配的 GPU runtime，不静默降级。
若新版本无法通过 GPU 验证，则报错并保留官方原版 /opt/WorkBuddy。
WORKBUDDY_GPU_MODE=software 可手动强制原版软件回退。
EOF
    ;;
  *) die "未知参数：$1" ;;
esac
