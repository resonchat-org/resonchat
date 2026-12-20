#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Prepare the web runtime after flutter pub get.
#
# Usage (from app/):
#   ./tool/prepare_web_assets.sh
#   ./tool/prepare_web_assets.sh --force

set -euo pipefail

if (( $# > 1 )); then
  echo "Usage: $0 [--force]" >&2
  exit 2
fi
force=0
case "${1:-}" in
  --force) force=1 ;;
  -h|--help) sed -n '5,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  '') ;;
  *) echo "unknown argument: $1" >&2; exit 2 ;;
esac

cd "$(dirname "$0")/.."
locked_version() {
  local version
  version=$(awk -v package="$1:" '
    /^  [^ ]/ { match_package = ($1 == package) }
    match_package && /^    version:/ { gsub(/"/, "", $2); print $2; exit }
  ' pubspec.lock)
  if [[ -z "$version" ]]; then
    echo "Missing $1 in pubspec.lock. Run flutter pub get first." >&2
    exit 1
  fi
  echo "$version"
}

download() {
  echo "Downloading $1"
  if command -v curl >/dev/null; then
    curl -fsSL --retry 3 -o "$2" "$1"
  else
    wget -q -O "$2" "$1"
  fi
}

prepare_drift() {
  local version package wasm
  version=$(locked_version drift)
  package="${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.dev/drift-$version"
  if [[ ! -s "$package/drift_worker.js" ]]; then
    echo "Missing drift $version in pub cache. Run flutter pub get first." >&2
    exit 1
  fi
  if (( !force )) && [[ -s web/sqlite3.wasm ]] &&
    cmp -s "$package/drift_worker.js" web/drift_worker.js; then
    return
  fi

  wasm="$package/extension/devtools/build/sqlite3.wasm"
  if [[ ! -f "$wasm" ]]; then wasm="$package/web/sqlite3.wasm"; fi
  if [[ ! -f "$wasm" ]]; then
    wasm="$tmp/sqlite3.wasm"
    download "https://github.com/simolus3/drift/releases/download/drift-$version/sqlite3.wasm" "$wasm"
  fi
  if [[ "$(od -An -t x1 -N 4 "$wasm" | tr -d ' \n')" != 0061736d ]]; then
    echo "Invalid sqlite3.wasm" >&2
    exit 1
  fi
  cp "$wasm" web/sqlite3.wasm
  cp "$package/drift_worker.js" web/drift_worker.js
}

# Hash the two runtime files from the verified v0.10.0 release ZIP.
# This also detects stale or damaged files on incremental builds.
verify_vodozemac() (
  cd "$1" || exit 1
  local check=(sha256sum)
  if ! command -v sha256sum >/dev/null; then check=(shasum -a 256); fi
  "${check[@]}" -c - <<'SUMS'
15a47f3162f72cab4a046c292884962db5abec4d42620e5481fcccdcccdd8667  vodozemac_bindings_dart.js
ea5fc1e6061aedb70c60950a0b7bd18152095ab564b3dfafad67534cb05e2cb8  vodozemac_bindings_dart_bg.wasm
SUMS
)

prepare_vodozemac() {
  local version
  version=$(locked_version vodozemac)
  if [[ "$version" != 0.10.0 ]]; then
    echo "Update the pinned vodozemac hashes in $0 for version $version" >&2
    exit 1
  fi
  if (( !force )) && verify_vodozemac web/vodozemac >/dev/null 2>&1; then
    return
  fi

  download "https://github.com/famedly/dart-vodozemac/releases/download/v$version/vodozemac-web.zip" "$tmp/web.zip"
  unzip -q "$tmp/web.zip" vodozemac_bindings_dart.js vodozemac_bindings_dart_bg.wasm -d "$tmp"
  verify_vodozemac "$tmp"
  mkdir -p web/vodozemac
  mv "$tmp"/vodozemac_bindings_dart{.js,_bg.wasm} web/vodozemac/
}

mkdir -p web
tmp=$(mktemp -d "${TMPDIR:-/tmp}/resonchat-web.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
prepare_drift
prepare_vodozemac
livekit="${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.dev/livekit_client-$(locked_version livekit_client)"
dart compile js --packages=.dart_tool/package_config.json -m --no-source-maps "$livekit/web/e2ee.worker.dart" -o "$tmp/e2ee.worker.dart.js"
cp "$tmp/e2ee.worker.dart.js" web/e2ee.worker.dart.js
echo "Drift, vodozemac and LiveKit web assets ready"
