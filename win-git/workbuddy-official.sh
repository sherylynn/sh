#!/usr/bin/env bash
set -euo pipefail

# 从腾讯官方 Linux ARM64 通道安装/更新原版 WorkBuddy；不替换 Electron、不打 GPU 补丁。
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
  # 旧快捷方式仍可能引用此路径：只保留 NewHome 会话适配，不修改应用。
  install -m 0755 "$SCRIPT_DIR/workbuddy-wayland.sh" "$LAUNCHER"
  if [[ -e /usr/local/bin/workbuddy || -L /usr/local/bin/workbuddy ]]; then
    [[ -L /usr/local/bin/workbuddy && "$(readlink -f /usr/local/bin/workbuddy)" == "$LAUNCHER" ]] ||
      die '/usr/local/bin/workbuddy 不是原有 NewHome 链接，请人工核对'
  fi
  ln -sfn workbuddy-wayland /usr/local/bin/workbuddy

  # /usr/bin 由官方 DEB 管理，注销旧的 150 优先级 GPU alternative。
  if command -v update-alternatives >/dev/null 2>&1; then
    if update-alternatives --list workbuddy 2>/dev/null | grep -Fxq "$LAUNCHER"; then
      update-alternatives --remove workbuddy "$LAUNCHER"
    fi
    [[ "$(readlink -f /usr/bin/workbuddy)" == /opt/WorkBuddy/workbuddy ]] ||
      die '官方 workbuddy alternative 未指向原版，请检查'
  fi

  local official_desktop=/usr/share/applications/workbuddy.desktop
  local user_desktop="$HOME/.local/share/applications/workbuddy.desktop"
  [[ -f "$official_desktop" ]] || die '官方包没有 desktop entry'
  mkdir -p "${user_desktop%/*}"
  if [[ -f "$user_desktop" ]] && grep -Fq "$LEGACY_DIR" "$user_desktop"; then
    mkdir -p "$CACHE_DIR"
    cp -a "$user_desktop" "$CACHE_DIR/legacy-desktop-entry.bak"
  fi
  # root chroot 下仅增加必需的会话启动适配；不指定 GPU 模式。
  cp "$official_desktop" "$user_desktop"
  sed -i 's@^Exec=.*@Exec=/usr/local/bin/workbuddy-wayland %U@' "$user_desktop"
  if command -v desktop-file-validate >/dev/null 2>&1; then
    desktop-file-validate "$user_desktop" 2>&1 || die 'desktop entry 校验失败'
  fi

  set +u
  PREFIX="${PREFIX:-}"
  TMPDIR="${TMPDIR:-}"
  . "$SCRIPT_DIR/toolsinit.sh"
  set -u
  local rcfile
  rcfile="$(toolsRC workbuddyrc)"
  cat > "$rcfile" <<'EOF'
# 官方原版 WorkBuddy ARM64 DEB；仅 NewHome root chroot 会话适配
alias workbuddy='/usr/local/bin/workbuddy-wayland'
alias workbuddy-data='/usr/local/bin/workbuddy-wayland'
EOF
  info '启动器已恢复官方程序，/usr/bin/workbuddy 由官方包管理，不再自动构建 GPU runtime'
}

cleanup_gpu_runtime() {
  # 仅移除本项目曾安装的 GPU 工具及明确标记为自建的 Electron 副本。
  # 不触碰正式 profile、测试 HOME、登录数据或官方 DEB。
  local runtime="$HOME/tools/workbuddy-electron" d
  if [[ -d "$runtime" ]]; then
    (
      flock -n 9 || die '仍有旧 GPU 升级进程，请退出后重试'
      for d in "$runtime/current" "$runtime/previous" "$runtime"/previous-*; do
        [[ -d "$d" && ! -L "$d" && -f "$d/.electron-version" && -f "$d/.workbuddy-asar-sha256" && -x "$d/electron" ]] || continue
        # 不删除仍被使用的自建 Electron 可执行文件。
        local exe
        for exe in /proc/[0-9]*/exe; do
          if [[ "$(readlink "$exe" 2>/dev/null || :)" == "$d/"* ]]; then
            die "旧 GPU 运行时仍在运行：$d；关闭后重新执行 --setup"
          fi
        done
        info "移除旧 GPU 运行时：$d"
        rm -rf -- "$d"
      done
    ) 9>"$runtime/.upgrade.lock"
  fi
  rm -f -- "$GPU_TOOLS/workbuddy-electron-gpu.sh" "$GPU_TOOLS/workbuddy-electron-gpu-check.cjs"
  rmdir "$GPU_TOOLS" 2>/dev/null || :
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
    configure_launcher
    cleanup_gpu_runtime
    ;;
  --gpu-runtime-install)
    die '自建 GPU 运行时已停用，请使用 --setup 恢复官方原版'
    ;;
  --setup)
    require_platform
    configure_launcher
    cleanup_gpu_runtime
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
    printf 'Launch policy: official DEB only; KGSL raster guard in root chroot (WebGL/compositing GPU retained)\n'
    dpkg -V workbuddy
    ;;
  --help|-h)
    cat <<'EOF'
官方原版 WorkBuddy ARM64 DEB：
  --install          安装最新腾讯官方 ARM64 DEB
  --update           仅更新官方 DEB，不打补丁、不替换 Electron
  --setup            修复原版启动入口并清理已退役 GPU 运行时（不下载）
  --cleanup-legacy   备份旧移植版启动配置，再删除 ~/tools/workbuddy-desktop
  --diagnose         查看官方包、入口和软件包完整性

桌面/终端直接执行 workbuddy；MCP root chroot 仅使用会话启动适配。
KGSL 默认仅禁用已验证花屏的 GPU rasterization，保留 GPU compositing/WebGL。可设 WORKBUDDY_RASTER_GUARD=off 临时关闭保护。旧 GPU 安装命令已停用。
EOF
    ;;
  *) die "未知参数：$1" ;;
esac
