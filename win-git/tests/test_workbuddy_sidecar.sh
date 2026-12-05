#!/usr/bin/env bash
set -Eeuo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d /tmp/workbuddy-sidecar-test-XXXXXX)"
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/home/tools/workbuddy-gpu/current" "$tmp/proc/123" "$tmp/official"
export HOME="$tmp/home" WB_CALLS="$tmp/calls" WB_STATE="$tmp/state" WB_ARGS="$tmp/args"
cat > "$tmp/runner" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$WB_ARGS"
SH
cat > "$tmp/manager" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$WB_CALLS"
[[ "$*" == --check-current && "$(cat "$WB_STATE")" == ready ]]
SH
printf '#!/bin/sh\nexit 0\n' > "$HOME/tools/workbuddy-gpu/current/electron"
cp "$HOME/tools/workbuddy-gpu/current/electron" "$tmp/official/workbuddy"
chmod +x "$tmp/runner" "$tmp/manager" "$tmp/official/workbuddy" "$HOME/tools/workbuddy-gpu/current/electron"
for script in workbuddy-gpu workbuddy-old; do
  sed -e 's@/usr/bin/newhome-wayland-run@'"$tmp"'/runner@g' \
      -e 's@/usr/local/libexec/newhome-workbuddy-gpu/workbuddy-gpu-runtime.sh@'"$tmp"'/manager@g' \
      -e 's@/opt/WorkBuddy/workbuddy@'"$tmp"'/official/workbuddy@g' \
      -e 's@/proc/\[0-9\]\*/exe@'"$tmp"'/proc/[0-9]*/exe@g' \
      -e 's@^PROC_ROOT=/proc$@PROC_ROOT='"$tmp"'/proc@' \
      "$root/$script.sh" > "$tmp/$script"
done
printf 'ready\n' > "$WB_STATE"
bash "$tmp/workbuddy-gpu" --test 'two words'
{ printf '%s\n' "$HOME/tools/workbuddy-gpu/current/electron" --ozone-platform=wayland; if (( EUID == 0 )); then echo --no-sandbox; fi; printf '%s\n' --test 'two words'; } > "$tmp/expected"
cmp "$tmp/expected" "$WB_ARGS"
[[ "$(cat "$WB_CALLS")" == --check-current ]]
bash "$tmp/workbuddy-old" --test 'two words'
{ printf '%s\n' "$tmp/official/workbuddy" --disable-gpu --disable-gpu-compositing; if (( EUID == 0 )); then echo --no-sandbox; fi; printf '%s\n' --test 'two words'; } > "$tmp/expected"
cmp "$tmp/expected" "$WB_ARGS"
# Stale copy must not rebuild, launch, or select another engine silently.
printf 'stale\n' > "$WB_STATE"
: > "$WB_CALLS"; rm -f "$WB_ARGS"
if bash "$tmp/workbuddy-gpu"; then exit 1; fi
[[ "$(cat "$WB_CALLS")" == --check-current && ! -e "$WB_ARGS" ]]
printf 'ready\n' > "$WB_STATE"
ln -s "$tmp/official/workbuddy" "$tmp/proc/123/exe"
if bash "$tmp/workbuddy-gpu"; then exit 1; fi
if bash "$tmp/workbuddy-old"; then exit 1; fi
[[ ! -e "$WB_ARGS" ]]
ln -sfn "$HOME/tools/workbuddy-gpu/current/electron" "$tmp/proc/123/exe"
if bash "$tmp/workbuddy-old"; then exit 1; fi
[[ ! -e "$WB_ARGS" ]]
# workbuddy-old is an explicit mode-switch request. Use synthetic /proc
# entries and Bash-only kill/sleep mocks: not a single real PID is signaled
# in these tests, and no user WorkBuddy process is stopped.
cat > "$tmp/mock-old-kill.sh" <<'SH_MOCK'
kill() {
  printf '%s %s\n' "$1" "$2" >> "$WB_SIGNAL_LOG"
  case "$1" in
    -TERM)
      if [[ "$WB_KILL_SCENARIO" == graceful ]]; then
        rm -f -- "$WB_FAKE_PROCS/$2/exe" "$WB_FAKE_PROCS/$2/cmdline"
        rm -f -- "$WB_FAKE_PROCS/124/exe" "$WB_FAKE_PROCS/124/cmdline"
      elif [[ "$WB_KILL_SCENARIO" == pid-reused ]]; then
        # Simulate PID reuse after SIGTERM; the helper exits but the integer
        # is now an unrelated executable. No follow-up SIGKILL is permitted.
        ln -sfn /usr/bin/not-workbuddy "$WB_FAKE_PROCS/$2/exe"
        rm -f -- "$WB_FAKE_PROCS/124/exe" "$WB_FAKE_PROCS/124/cmdline"
      fi ;;
    -KILL)
      if [[ "$WB_KILL_SCENARIO" == escalation ]]; then
        rm -f -- "$WB_FAKE_PROCS/123/exe" "$WB_FAKE_PROCS/123/cmdline"
        rm -f -- "$WB_FAKE_PROCS/124/exe" "$WB_FAKE_PROCS/124/cmdline"
      fi ;;
  esac
  return 0
}
sleep() { :; }
SH_MOCK
export WB_FAKE_PROCS="$tmp/proc" WB_SIGNAL_LOG="$tmp/signal-log"
make_mock_gpu() {
  mkdir -p "$tmp/proc/123" "$tmp/proc/124"
  ln -sfn "$HOME/tools/workbuddy-gpu/current/electron" "$tmp/proc/123/exe"
  printf '%s\0' "$HOME/tools/workbuddy-gpu/current/electron" '--ozone-platform=wayland' '--no-sandbox' > "$tmp/proc/123/cmdline"
  ln -sfn "$HOME/tools/workbuddy-gpu/current/electron" "$tmp/proc/124/exe"
  printf '%s\0' "$HOME/tools/workbuddy-gpu/current/electron" '--type=gpu-process' > "$tmp/proc/124/cmdline"
  rm -f -- "$WB_ARGS" "$WB_SIGNAL_LOG"
}
# Graceful TERM must stop only the verified browser parent, wait for helpers,
# and then launch the official version with both software flags.
make_mock_gpu
export WB_KILL_SCENARIO=graceful
BASH_ENV="$tmp/mock-old-kill.sh" bash "$tmp/workbuddy-old" --test 'two words'
[[ "$(cat "$WB_SIGNAL_LOG")" == '-TERM 123' ]]
{ printf '%s\n' "$tmp/official/workbuddy" --disable-gpu --disable-gpu-compositing;
  if (( EUID == 0 )); then echo --no-sandbox; fi
  printf '%s\n' --test 'two words'; } > "$tmp/expected"
cmp "$tmp/expected" "$WB_ARGS"

# Multiple independently verified GPU main PIDs: stop each without signaling
# helper PID 124 (which exits as part of browser shutdown).
make_mock_gpu
mkdir -p "$tmp/proc/126"
ln -sfn "$HOME/tools/workbuddy-gpu/current/electron" "$tmp/proc/126/exe"
printf '%s\0' "$HOME/tools/workbuddy-gpu/current/electron" '--ozone-platform=wayland' > "$tmp/proc/126/cmdline"
export WB_KILL_SCENARIO=graceful
BASH_ENV="$tmp/mock-old-kill.sh" bash "$tmp/workbuddy-old" --test 'two words'
printf '%s\n' '-TERM 123' '-TERM 126' > "$tmp/expected-multiple"
cmp "$tmp/expected-multiple" "$WB_SIGNAL_LOG"
cmp "$tmp/expected" "$WB_ARGS"

# PID reuse between TERM and escalation: do not signal the new foreign
# executable (even though its numeric PID is identical).
make_mock_gpu
export WB_KILL_SCENARIO=pid-reused
BASH_ENV="$tmp/mock-old-kill.sh" bash "$tmp/workbuddy-old" --test 'two words'
[[ "$(cat "$WB_SIGNAL_LOG")" == '-TERM 123' ]]
[[ "$(readlink "$tmp/proc/123/exe")" == /usr/bin/not-workbuddy ]]
cmp "$tmp/expected" "$WB_ARGS"

# An Electron browser that ignores TERM should receive SIGKILL only after the
# bounded grace window; helper 124 is not sent any signal by PID.
make_mock_gpu
export WB_KILL_SCENARIO=escalation
BASH_ENV="$tmp/mock-old-kill.sh" bash "$tmp/workbuddy-old" --test 'two words'
printf '%s\n' '-TERM 123' '-KILL 123' > "$tmp/expected-kills"
cmp "$tmp/expected-kills" "$WB_SIGNAL_LOG"
cmp "$tmp/expected" "$WB_ARGS"

# If even verified browser KILL cannot stop the GPU runtime, fail closed:
# do not attempt to open a competing official WorkBuddy.
make_mock_gpu
export WB_KILL_SCENARIO=stuck
if BASH_ENV="$tmp/mock-old-kill.sh" bash "$tmp/workbuddy-old" --test   > "$tmp/stuck.out" 2>&1; then
  echo 'workbuddy-old launched while GPU runtime still owned the profile' >&2
  exit 1
fi
cmp "$tmp/expected-kills" "$WB_SIGNAL_LOG"
[[ ! -e "$WB_ARGS" ]]
grep -Fq 'GPU WorkBuddy 仍有进程' "$tmp/stuck.out"

# No verified GPU main: a child-only --type=renderer must never be killed by
# PID reuse or by blindly signaling any Electron process; refuse overlap.
make_mock_gpu
rm -f -- "$tmp/proc/123/exe" "$tmp/proc/123/cmdline"
export WB_KILL_SCENARIO=graceful
if BASH_ENV="$tmp/mock-old-kill.sh" bash "$tmp/workbuddy-old" --test   > "$tmp/helper.out" 2>&1; then
  echo 'workbuddy-old opened while a detached GPU helper still lived' >&2
  exit 1
fi
[[ ! -e "$WB_SIGNAL_LOG" && ! -e "$WB_ARGS" ]]
grep -Fq 'GPU WorkBuddy 仍有进程' "$tmp/helper.out"

# Unrelated executable in the process table must not block the switch and
# must not be signaled, even if its fake argv contains the GPU executable.
rm -f -- "$tmp/proc/124/exe" "$tmp/proc/124/cmdline"
mkdir -p "$tmp/proc/125"
ln -sfn /usr/bin/not-workbuddy "$tmp/proc/125/exe"
printf '%s\0' "$HOME/tools/workbuddy-gpu/current/electron" > "$tmp/proc/125/cmdline"
BASH_ENV="$tmp/mock-old-kill.sh" bash "$tmp/workbuddy-old" --test 'two words'
[[ ! -e "$WB_SIGNAL_LOG" ]]
cmp "$tmp/expected" "$WB_ARGS"

# Validate the actual configure_entries function inside a private directory.
# Never modify real /usr/local/bin from this test.
python3 - "$root/workbuddy-gpu-runtime.sh" "$tmp/configure-entry-function.sh" <<'PY_EXTRACT'
from pathlib import Path
import sys
text=Path(sys.argv[1]).read_text()
start=text.index("configure_entries() {")
end=text.index("\nwith_install_lock() {",start)
Path(sys.argv[2]).write_text(text[start:end]+"\n")
PY_EXTRACT
(
  SCRIPT_DIR="$root"
  TOOLS_DIR="$tmp/entry-tools"
  LAUNCHER_DIR="$tmp/entry-bin"
  mkdir -p "$TOOLS_DIR" "$LAUNCHER_DIR"
  die() { echo "mock installer rejected: $*" >&2; exit 8; }
  source "$tmp/configure-entry-function.sh"
  ln -s workbuddy-wayland "$LAUNCHER_DIR/workbuddy"
  configure_entries
  [[ "$(readlink "$LAUNCHER_DIR/workbuddy")" == workbuddy-gpu ]]
  [[ "$(readlink -f "$LAUNCHER_DIR/workbuddy-old")" == "$TOOLS_DIR/workbuddy-old.sh" ]]
  [[ "$(readlink -f "$LAUNCHER_DIR/workbuddy-gpu")" == "$TOOLS_DIR/workbuddy-gpu.sh" ]]
  cmp "$TOOLS_DIR/workbuddy-gpu.sh" "$root/workbuddy-gpu.sh"
  configure_entries  # idempotent after official update
  [[ "$(readlink "$LAUNCHER_DIR/workbuddy")" == workbuddy-gpu ]]
  ln -sfn /different-user-command "$LAUNCHER_DIR/workbuddy"
  if (configure_entries) >"$tmp/reject.stdout" 2>"$tmp/reject.stderr"; then
    echo 'manager clobbered an unrelated default command' >&2; exit 1
  fi
  [[ "$(readlink "$LAUNCHER_DIR/workbuddy")" == /different-user-command ]]
)
# The official updater may choose the GPU sidecar, but never build/replace it.
! grep -Fq 'workbuddy-gpu-runtime.sh' "$root/workbuddy-official.sh"
! grep -Fq 'tools/workbuddy-gpu' "$root/workbuddy-official.sh"
grep -Fq 'ln -sfn "$primary" /usr/local/bin/workbuddy' "$root/workbuddy-official.sh"
grep -Fq "alias workbuddy='/usr/local/bin/workbuddy'" "$root/workbuddy-official.sh"
grep -Fq 'Exec=/usr/local/bin/workbuddy %U' "$root/workbuddy-official.sh"
echo 'WorkBuddy sidecar: PASS (GPU/old routing, default promotion, idempotence, unknown link fail-closed, stale refusal, active instance guards, no auto rebuild)'
