#!/usr/bin/env bash
set -Eeuo pipefail

# Mock launcher dependencies only; neither a real GUI nor the official DEB is touched.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d /tmp/newhome-workbuddy-gpu-launch-XXXXXX)"
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/runtime/current"

cat > "$tmp/runtime/current/electron" <<'SH'
#!/usr/bin/env bash
printf 'GPU %s\n' "$*" > "$WB_TEST_RESULT"
SH
cat > "$tmp/official" <<'SH'
#!/usr/bin/env bash
printf 'OFFICIAL %s\n' "$*" > "$WB_TEST_RESULT"
SH
cat > "$tmp/runner" <<'SH'
#!/usr/bin/env bash
exec "$@"
SH
cat > "$tmp/updater" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$WB_TEST_UPDATES"
case "$1" in
  --check-current) [[ "$(cat "$WB_TEST_STATE")" == ready ]] ;;
  --ensure)
    [[ "$(cat "$WB_TEST_STATE")" != fail ]] || exit 31
    printf 'ready\n' > "$WB_TEST_STATE"
    ;;
  *) exit 2 ;;
esac
SH
chmod 0755 "$tmp/runtime/current/electron" "$tmp/official" "$tmp/runner" "$tmp/updater"

# Copy the production launcher and substitute only its two fixed executable paths
# to prevent opening a real app or connecting to the live NewHome compositor.
sed -e 's@^OFFICIAL_APP=/opt/WorkBuddy/workbuddy$@OFFICIAL_APP='"$tmp"'/official@' \
    -e 's@^RUNNER=/usr/bin/newhome-wayland-run$@RUNNER='"$tmp"'/runner@' \
    "$root/win-git/workbuddy-wayland.sh" > "$tmp/launcher"
chmod 0755 "$tmp/launcher"

export WB_TEST_RESULT="$tmp/result"
export WB_TEST_UPDATES="$tmp/updates"
export WB_TEST_STATE="$tmp/state"
export WORKBUDDY_GPU_INSTALLER="$tmp/updater"
export WORKBUDDY_ELECTRON_RUNTIME_DIR="$tmp/runtime"

printf 'ready\n' > "$WB_TEST_STATE"
: > "$WB_TEST_UPDATES"
"$tmp/launcher" --test-healthy
grep -Fq 'GPU --ozone-platform=wayland' "$WB_TEST_RESULT"
! grep -Fq -- '--disable-gpu' "$WB_TEST_RESULT"
! grep -Fq -- '--ensure' "$WB_TEST_UPDATES"

printf 'stale\n' > "$WB_TEST_STATE"
: > "$WB_TEST_UPDATES"
"$tmp/launcher" --test-after-update
grep -Fxq -- '--ensure' "$WB_TEST_UPDATES"
grep -Fq 'GPU --ozone-platform=wayland' "$WB_TEST_RESULT"
! grep -Fq -- '--disable-gpu' "$WB_TEST_RESULT"

printf 'fail\n' > "$WB_TEST_STATE"
: > "$WB_TEST_UPDATES"
: > "$WB_TEST_RESULT"
if "$tmp/launcher" --test-failed-update >"$tmp/error.log" 2>&1; then
  echo 'FAIL: stale runtime must not silently run official software fallback' >&2
  exit 1
fi
grep -Fxq -- '--ensure' "$WB_TEST_UPDATES"
[[ ! -s "$WB_TEST_RESULT" ]]
grep -Fq '不会暗中运行旧版软件渲染' "$tmp/error.log"

WORKBUDDY_GPU_MODE=software "$tmp/launcher" --test-explicit-fallback
grep -Fq 'OFFICIAL --ozone-platform=wayland' "$WB_TEST_RESULT"
grep -Fq -- '--disable-gpu' "$WB_TEST_RESULT"

echo 'WorkBuddy GPU default launcher: 4 cases PASS (healthy, stale auto-upgrade, failed upgrade, explicit software)'
