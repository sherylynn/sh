#!/usr/bin/env bash
set -euo pipefail
# Original Tencent Debian binary with software-only rendering.
# workbuddy-old is an explicit user request to switch away from the GPU
# runtime: terminate only its verified Electron main process and wait for the
# GUI/helpers to exit before starting the original (single-instance) app.
OFFICIAL=/opt/WorkBuddy/workbuddy
RUNNER=/usr/bin/newhome-wayland-run
GPU_RUNTIME="$HOME/tools/workbuddy-gpu/current/electron"
PROC_ROOT=/proc

die() { printf 'WorkBuddy 切换失败：%s\n' "$*" >&2; exit 1; }

[[ -x "$OFFICIAL" && -x "$RUNNER" ]] ||
  die '官方 WorkBuddy 或 NewHome 会话入口缺失'
command -v flock >/dev/null 2>&1 || die '缺少 flock'

# Serialize the transition itself, not the whole lifetime of the app. Each
# sidecar startup checks the opposite binary before launching. In particular,
# do not send pkill -f or signals to a process group: WorkBuddy may own agent
# jobs and other unrelated child processes.
LOCK_DIR="$HOME/.cache/newhome-workbuddy"
[[ ! -L "$LOCK_DIR" ]] || die '锁目录不能是符号链接'
mkdir -p -m 0700 "$LOCK_DIR"
[[ -d "$LOCK_DIR" && ! -L "$LOCK_DIR" ]] || die '不安全的锁目录'
chmod 0700 "$LOCK_DIR"
LOCK_FILE="$LOCK_DIR/mode-switch.lock"
umask 077
exec 9>"$LOCK_FILE"
flock -w 8 9 || die '另一个 WorkBuddy 模式切换还未结束'

gpu_main() {
  local pid="$1" exe="$PROC_ROOT/$pid/exe" file="$PROC_ROOT/$pid/cmdline"
  [[ "$pid" =~ ^[0-9]+$ && -r "$file" ]] || return 1
  [[ "$(readlink "$exe" 2>/dev/null || :)" == "$GPU_RUNTIME" ]] || return 1
  local -a words=()
  mapfile -d '' -t words < "$file" || return 1
  [[ ${#words[@]} -gt 0 && "${words[0]}" == "$GPU_RUNTIME" ]] || return 1
  local part
  for part in "${words[@]:1}"; do
    # Only top-level Electron. Never signal --type=gpu-process, renderer,
    # zygote, CLI prewarm, or daemon processes as if they were a browser main.
    case "$part" in
      --type=*|--disable-warning=*|--prewarm*|--optimize-for-size|*/app.asar/*|*/cli/bin/codebuddy)
        return 1 ;;
    esac
  done
}

gpu_any() {
  local exe
  for exe in "$PROC_ROOT"/[0-9]*/exe; do
    [[ "$(readlink "$exe" 2>/dev/null || :)" == "$GPU_RUNTIME" ]] && return 0
  done
  return 1
}

# Do not kill an already-running official software session. A fresh old
# invocation in that case should not fork a second instance or clobber data.
for exe in "$PROC_ROOT"/[0-9]*/exe; do
  if [[ "$(readlink "$exe" 2>/dev/null || :)" == "$OFFICIAL" ]]; then
    die '官方 WorkBuddy 已经在运行，请先通过现有窗口继续使用'
  fi
done

gpu_mains=()
for exe in "$PROC_ROOT"/[0-9]*/exe; do
  pid="${exe%/exe}"; pid="${pid##*/}"
  if gpu_main "$pid"; then gpu_mains+=("$pid"); fi
done

if (( ${#gpu_mains[@]} )); then
  printf 'workbuddy-old：正在停止 GPU WorkBuddy 主进程（PID：%s），再启动官方软件模式。\n' \
    "${gpu_mains[*]}" >&2
  for pid in "${gpu_mains[@]}"; do
    # A process may have exited and its PID been reused. Verify its exe and
    # argv again immediately before signaling it.
    if gpu_main "$pid"; then kill -TERM "$pid" 2>/dev/null || :; fi
  done
  for ((i=0; i<30; i++)); do
    gpu_any || break
    sleep 0.2
  done
  # If Electron's main process ignored graceful TERM, make the requested
  # switch explicit. Never send SIGKILL to an unverified/reused PID.
  for pid in "${gpu_mains[@]}"; do
    if gpu_main "$pid"; then
      printf 'workbuddy-old：GPU 主进程 %s 未退出，发送 SIGKILL。\n' "$pid" >&2
      kill -KILL "$pid" 2>/dev/null || :
    fi
  done
  for ((i=0; i<20; i++)); do
    gpu_any || break
    sleep 0.2
  done
fi

# Unknown/remaining Electron owners are not safe to kill by name. Refuse to
# start an overlapping second WorkBuddy if helpers or a racing launch remain.
gpu_any && die 'GPU WorkBuddy 仍有进程持有运行时；未强杀其它进程，已拒绝启动第二实例'
# The old mode also must not run while another official instance races in.
for exe in "$PROC_ROOT"/[0-9]*/exe; do
  [[ "$(readlink "$exe" 2>/dev/null || :)" == "$OFFICIAL" ]] &&
    die '官方 WorkBuddy 已被其他入口启动，拒绝创建重复实例'
done

export NEWHOME_WAYLAND_SHM_ALLOCATOR=0 NEWHOME_WAYLAND_SHM_DIAGNOSTIC=0
args=(--disable-gpu --disable-gpu-compositing)
if (( EUID == 0 )); then args+=(--no-sandbox); fi
# Do not hold the switch lock for the lifetime of the GUI.
flock -u 9
exec 9>&-
exec "$RUNNER" "$OFFICIAL" "${args[@]}" "$@"
