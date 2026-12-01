#!/usr/bin/env bash
set -Eeuo pipefail

# Verify that stale DMG provisioning commands can't resurrect the old ARM64
# runtime, change the shared workbuddy CLI, or purge official WorkBuddy data.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d /tmp/workbuddy-legacy-route-XXXXXX)"
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/source"
cp "$root/win-git/workbuddy-desktop.sh" "$tmp/source/workbuddy-desktop.sh"

cat > "$tmp/bin/uname" <<'SH'
#!/usr/bin/env bash
case "$1" in
  -s) echo Linux ;;
  -m) echo aarch64 ;;
  *) exec /usr/bin/uname "$@" ;;
esac
SH
cat > "$tmp/source/workbuddy-official.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$WB_LEGACY_ROUTING_LOG"
SH
chmod +x "$tmp/bin/uname" "$tmp/source/workbuddy-official.sh"
export PATH="$tmp/bin:$PATH"
export WB_LEGACY_ROUTING_LOG="$tmp/official-calls"
unset WORKBUDDY_ENABLE_LEGACY_DMG

expect_route() {
  local expected="$1"; shift
  : > "$WB_LEGACY_ROUTING_LOG"
  bash "$tmp/source/workbuddy-desktop.sh" "$@"
  [[ "$(cat "$WB_LEGACY_ROUTING_LOG")" == "$expected" ]] || {
    echo "FAIL: expected official call [$expected] for [$*]" >&2; exit 1;
  }
}

expect_route --install
expect_route --install --install
expect_route --update --update
expect_route --update --update --yes
expect_route --setup --setup
expect_route --gpu-runtime-install --gpu-runtime-install
expect_route --diagnose --diagnose
expect_route --help --help

: > "$WB_LEGACY_ROUTING_LOG"
bash "$tmp/source/workbuddy-desktop.sh" --dry-run > "$tmp/dry-run.txt"
grep -Fq '官方 DEB' "$tmp/dry-run.txt"
[[ ! -s "$WB_LEGACY_ROUTING_LOG" ]]

for blocked in --dmg --electron-zip --no-native --stub-telemetry --uninstall --purge-data patch; do
  : > "$WB_LEGACY_ROUTING_LOG"
  if bash "$tmp/source/workbuddy-desktop.sh" "$blocked" > "$tmp/rejected.txt" 2>&1; then
    echo "FAIL: legacy action $blocked unexpectedly succeeded" >&2; exit 1
  fi
  [[ ! -s "$WB_LEGACY_ROUTING_LOG" ]] || {
    echo "FAIL: legacy action $blocked called official installer" >&2; exit 1
  }
done

echo 'WorkBuddy ARM64 Legacy routing: PASS (8 official delegates, dry-run, 7 rejected legacy actions)'
