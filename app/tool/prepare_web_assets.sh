#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Prepare the web runtime after flutter pub get.
#
# The omemo_pq wasm module is built from vendor/pq-omemo-2 with wasm-pack.
# Set that up with `./scripts/setup_rust.sh --web` from the repository root.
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
REPO_ROOT="$(cd .. && pwd)"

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
  local version hash worker
  version=$(locked_version sqlite3)
  [[ "$version" == 3.9.3 ]] || { echo "Update sqlite3mc.wasm checksum for $version" >&2; exit 1; }
  hash=92f4d05a91b3a89b6d68720cd16c46c1a455c23f4a5c2e447259ed84c168bb2f
  local check=(sha256sum)
  if ! command -v sha256sum >/dev/null; then check=(shasum -a 256); fi
  if (( force )) || ! echo "$hash  web/sqlite3mc.wasm" | "${check[@]}" -c - >/dev/null 2>&1; then
    download "https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-$version/sqlite3mc.wasm" "$tmp/sqlite3mc.wasm"
    echo "$hash  $tmp/sqlite3mc.wasm" | "${check[@]}" -c -
    cp "$tmp/sqlite3mc.wasm" web/
  fi
  for worker in database_worker password_worker; do
    dart compile js --packages=.dart_tool/package_config.json -O2 --no-source-maps "tool/workers/$worker.dart" -o "$tmp/$worker.js"
    cp "$tmp/$worker.js" web/
  done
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

prepare_omemo_pq() {
  local vendor="$REPO_ROOT/vendor/pq-omemo-2"
  local crate="$vendor/dart/rust"
  local pkg=web/pkg
  local js="$pkg/omemo_pq_frb.js"
  local wasm="$pkg/omemo_pq_frb_bg.wasm"
  if (( !force )) && [[ -s "$js" && -s "$wasm" ]] &&
    [[ -z "$(find "$vendor" \( -path "$crate/target" -o -path "$vendor/.git" \) -prune \
      -o -type f \( -newer "$js" -o -newer "$wasm" \) -print -quit)" ]]; then
    return
  fi

  local wasm_pack
  wasm_pack="$(command -v wasm-pack || true)"
  if [[ -z "$wasm_pack" && -x "$HOME/.cargo/bin/wasm-pack" ]]; then
    wasm_pack="$HOME/.cargo/bin/wasm-pack"
  fi
  if [[ -z "$wasm_pack" ]]; then
    echo "wasm-pack not found. Run ./scripts/setup_rust.sh --web from the repository root." >&2
    exit 1
  fi
  echo "Building omemo_pq wasm module"
  (
    cd "$crate"
    PATH="$HOME/.cargo/bin:$PATH" "$wasm_pack" build --target no-modules --release \
      --out-dir target/wasm32/ --out-name omemo_pq_frb --no-typescript -- --locked
  )
  mkdir -p "$pkg"
  cp "$crate/target/wasm32/omemo_pq_frb.js" "$js"
  cp "$crate/target/wasm32/omemo_pq_frb_bg.wasm" "$wasm"
}

mkdir -p web
tmp=$(mktemp -d "${TMPDIR:-/tmp}/resonchat-web.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
prepare_drift
prepare_vodozemac
prepare_omemo_pq
livekit="${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.dev/livekit_client-$(locked_version livekit_client)"
dart compile js --packages=.dart_tool/package_config.json -m --no-source-maps "$livekit/web/e2ee.worker.dart" -o "$tmp/e2ee.worker.dart.js"
cp "$tmp/e2ee.worker.dart.js" web/e2ee.worker.dart.js
echo "Drift, vodozemac, LiveKit and omemo_pq web assets ready"
