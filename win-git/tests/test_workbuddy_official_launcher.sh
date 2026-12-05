#!/usr/bin/env bash
set -Eeuo pipefail
# Regression: neither an old GPU mode nor stale runtime metadata can redirect
# the official launcher, and install/update call only the official DEB path.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d /tmp/workbuddy-official-route-XXXXXX)"
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/runtime/current" "$tmp/bin"
cat > "$tmp/official" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$WB_RESULT"
SH
cat > "$tmp/runner" <<'SH'
#!/usr/bin/env bash
[[ "$NEWHOME_WAYLAND_SHM_ALLOCATOR" == 0 && "$NEWHOME_WAYLAND_SHM_DIAGNOSTIC" == 0 ]]
exec "$@"
SH
cat > "$tmp/runtime/current/electron" <<'SH'
#!/usr/bin/env bash
printf 'unexpected GPU runtime\n' >> "$WB_UNEXPECTED"
exit 99
SH
cp "$tmp/runtime/current/electron" "$tmp/updater"
chmod +x "$tmp/official" "$tmp/runner" "$tmp/runtime/current/electron" "$tmp/updater"
sed -e 's@^OFFICIAL_APP=/opt/WorkBuddy/workbuddy$@OFFICIAL_APP='"$tmp"'/official@' \
    -e 's@^RUNNER=/usr/bin/newhome-wayland-run$@RUNNER='"$tmp"'/runner@' \
    "$root/workbuddy-wayland.sh" > "$tmp/launcher"
export WB_RESULT="$tmp/result" WB_UNEXPECTED="$tmp/unexpected"
export WORKBUDDY_ELECTRON_RUNTIME_DIR="$tmp/runtime" WORKBUDDY_GPU_INSTALLER="$tmp/updater"
for mode in auto hardware software kgsl-experimental; do
  WORKBUDDY_GPU_MODE="$mode" WORKBUDDY_RASTER_GUARD=off bash "$tmp/launcher" --test-arg 'two words'
  if (( EUID == 0 )); then printf '%s\n' --no-sandbox --test-arg 'two words'; else printf '%s\n' --test-arg 'two words'; fi > "$tmp/expected"
  cmp "$tmp/expected" "$WB_RESULT"
  [[ ! -e "$WB_UNEXPECTED" ]]
done
# KGSL raster workaround is scoped to the launcher. It keeps the official app,
# enables GPU compositing/WebGL, and disables only the corrupt raster stage.
WORKBUDDY_RASTER_GUARD=on bash "$tmp/launcher" --test-arg 'two words'
if (( EUID == 0 )); then
  printf '%s\n' --no-sandbox --disable-gpu-rasterization --test-arg 'two words'
else
  printf '%s\n' --disable-gpu-rasterization --test-arg 'two words'
fi > "$tmp/expected"
cmp "$tmp/expected" "$WB_RESULT"
# Existing callers with explicit Chromium switches retain control, no duplicate
# or contradictory raster flag is appended.
for explicit in --disable-gpu --disable-gpu-compositing --disable-gpu-rasterization --enable-gpu-rasterization; do
  WORKBUDDY_RASTER_GUARD=on bash "$tmp/launcher" "$explicit" --test-arg
  if (( EUID == 0 )); then
    printf '%s\n' --no-sandbox "$explicit" --test-arg
  else
    printf '%s\n' "$explicit" --test-arg
  fi > "$tmp/expected"
  cmp "$tmp/expected" "$WB_RESULT"
done
# Auto on Android KGSL, untouched official CLI elsewhere.
WORKBUDDY_RASTER_GUARD=auto bash "$tmp/launcher" --test-arg
{
  (( EUID != 0 )) || printf '%s\n' --no-sandbox
  if [[ -c /dev/kgsl-3d0 ]]; then printf '%s\n' --disable-gpu-rasterization; fi
  printf '%s\n' --test-arg
} > "$tmp/expected"
cmp "$tmp/expected" "$WB_RESULT"
# Invalid policy must fail closed without invoking the WorkBuddy executable.
rm -f -- "$WB_RESULT"
if WORKBUDDY_RASTER_GUARD=invalid bash "$tmp/launcher" --test-arg >/dev/null 2>&1; then
  echo 'invalid raster policy was accepted' >&2; exit 1
fi
[[ ! -e "$WB_RESULT" && ! -e "$WB_UNEXPECTED" ]]
# Execute the real option dispatcher with mock system operations (no network,
# no root changes). The retired GPU entry must never run even if present.
python3 - "$root/workbuddy-official.sh" "$tmp/installer" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text()
case=s.index('case "${1:---help}" in')
prefix=s[:case]
# Replace operations only; preserve actual production dispatch.
Path(sys.argv[2]).write_text(prefix+'''\nrequire_platform() { :; }
fetch_official_deb() { printf '%s\\n' /official/workbuddy.deb; }
configure_launcher() { printf 'configure\\n' >> "$WB_INSTALL_LOG"; }
cleanup_gpu_runtime() { printf 'cleanup\\n' >> "$WB_INSTALL_LOG"; }
apt-get() { printf 'apt %s\\n' "$*" >> "$WB_INSTALL_LOG"; }
'''+s[case:])
PY
cp "$tmp/updater" "$tmp/workbuddy-electron-gpu.sh"
export WB_INSTALL_LOG="$tmp/install-log"
for mode in --install --update; do
  : > "$WB_INSTALL_LOG"
  bash "$tmp/installer" "$mode"
  printf '%s\n' 'apt install -y --no-install-recommends /official/workbuddy.deb' configure cleanup > "$tmp/expected-install"
  cmp "$tmp/expected-install" "$WB_INSTALL_LOG"
  [[ ! -e "$WB_UNEXPECTED" ]]
done
: > "$WB_INSTALL_LOG"
bash "$tmp/installer" --setup
printf '%s\n' configure cleanup > "$tmp/expected-install"
cmp "$tmp/expected-install" "$WB_INSTALL_LOG"
if bash "$tmp/installer" --gpu-runtime-install; then exit 1; fi
if bash "$root/workbuddy-electron-gpu.sh" --install; then exit 1; fi
[[ ! -e "$WB_UNEXPECTED" ]]
echo 'WorkBuddy official-only: PASS (4 legacy GPU modes, KGSL raster A/B policy, explicit override, install, update, setup, retired entry rejection)'
