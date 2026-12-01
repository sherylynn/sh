#!/usr/bin/env bash
set -Eeuo pipefail

# Contract: future official DEB upgrades must invalidate the GPU runtime so
# that a normal `workbuddy` launch rebuilds it instead of silently downgrading.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
check="$root/win-git/workbuddy-electron-gpu.sh"

if ! dpkg-query -W -f='${Status}' workbuddy 2>/dev/null | grep -q 'install ok installed'; then
  echo 'SKIP: official WorkBuddy ARM64 DEB is not installed'
  exit 0
fi

tmp=$(mktemp -d /tmp/newhome-workbuddy-gpu-version-XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/current"
printf '#!/bin/sh\nexit 0\n' > "$tmp/current/electron"
chmod 0755 "$tmp/current/electron"
version=$(dpkg-query -W -f='${Version}' workbuddy)
sha=$(sha256sum /opt/WorkBuddy/resources/app.asar | awk '{print $1}')
printf '%s\n' '45.5.0' > "$tmp/current/.electron-version"
printf '%s\n' "$sha" > "$tmp/current/.workbuddy-asar-sha256"
printf '%s\n' "$version" > "$tmp/current/.workbuddy-package-version"

WORKBUDDY_ELECTRON_RUNTIME_DIR="$tmp" "$check" --check-current

# A new DEB version must be considered stale even if app.asar stays unchanged.
printf '%s\n' '9999.0-future' > "$tmp/current/.workbuddy-package-version"
if WORKBUDDY_ELECTRON_RUNTIME_DIR="$tmp" "$check" --check-current; then
  echo 'FAIL: a future package version incorrectly passed verification' >&2
  exit 1
fi
printf '%s\n' "$version" > "$tmp/current/.workbuddy-package-version"

printf '%064d\n' 0 > "$tmp/current/.workbuddy-asar-sha256"
if WORKBUDDY_ELECTRON_RUNTIME_DIR="$tmp" "$check" --check-current; then
  echo 'FAIL: a changed official app.asar incorrectly passed verification' >&2
  exit 1
fi
printf '%s\n' "$sha" > "$tmp/current/.workbuddy-asar-sha256"

printf '%s\n' '37.10.3' > "$tmp/current/.electron-version"
if WORKBUDDY_ELECTRON_RUNTIME_DIR="$tmp" "$check" --check-current; then
  echo 'FAIL: obsolete Electron runtime incorrectly passed verification' >&2
  exit 1
fi

echo 'WorkBuddy GPU package version: 4 cases PASS (current, future DEB, changed app, old Electron)'
