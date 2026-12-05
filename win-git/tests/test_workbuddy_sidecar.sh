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
# The official updater does not invoke or clean this opt-in sidecar.
! grep -Fq 'workbuddy-gpu-runtime.sh' "$root/workbuddy-official.sh"
! grep -Fq 'tools/workbuddy-gpu' "$root/workbuddy-official.sh"
echo 'WorkBuddy sidecar: PASS (GPU/old routing, stale refusal, active instance guards, no official update hook)'
