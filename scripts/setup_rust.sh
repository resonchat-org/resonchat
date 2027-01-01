#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Toolchain for the omemo_pq native library. Its build hook
# (vendor/pq-omemo-2/dart/hook/build.dart) compiles the Rust crate with cargo
# during `flutter build` / `flutter test`, so every build machine needs:
#   - rustup with the toolchain pinned in vendor/pq-omemo-2/rust-toolchain
#   - the Rust targets of the platforms being built
#   - protoc (libsignal-protocol generates its protobuf code at build time)
#   - for web: the wasm32-unknown-unknown target and wasm-pack, which
#     app/tool/prepare_web_assets.sh runs to produce
#     app/web/pkg/omemo_pq_frb{.js,_bg.wasm}
#
# Usage (from repo root):
#   ./scripts/setup_rust.sh                       # host target only
#   ./scripts/setup_rust.sh --android arm         # + aarch64-linux-android
#   ./scripts/setup_rust.sh --android all         # + every APK ABI
#   ./scripts/setup_rust.sh --web                 # + wasm32 target, wasm-pack
#   ./scripts/setup_rust.sh aarch64-apple-ios     # any extra rustc target

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PIN="$HERE/../vendor/pq-omemo-2/rust-toolchain"

WASM_PACK_VERSION=0.15.0

TARGETS=()
WEB=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --android)
      case "${2:-}" in
        ''|--*) abi=all ;;
        *) abi="$2"; shift ;;
      esac
      case "$abi" in
        arm|arm64) TARGETS+=(aarch64-linux-android) ;;
        x86|x64|x86_64) TARGETS+=(x86_64-linux-android) ;;
        all) TARGETS+=(aarch64-linux-android x86_64-linux-android) ;;
        *)
          echo "error: unknown --android $abi (want arm|x86|all)" >&2
          exit 1
          ;;
      esac
      ;;
    --web)
      WEB=1
      TARGETS+=(wasm32-unknown-unknown)
      ;;
    -h|--help)
      sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) TARGETS+=("$1") ;;
  esac
  shift
done

if [[ ! -f "$PIN" ]]; then
  echo "missing $PIN — run: git submodule update --init vendor/pq-omemo-2" >&2
  exit 1
fi
TOOLCHAIN="$(tr -d '[:space:]' < "$PIN")"

if ! command -v rustup >/dev/null 2>&1; then
  if [[ -x "$HOME/.cargo/bin/rustup" ]]; then
    export PATH="$HOME/.cargo/bin:$PATH"
  else
    echo "rustup required: https://rustup.rs" >&2
    exit 1
  fi
fi

echo "==> rust $TOOLCHAIN"
rustup toolchain install "$TOOLCHAIN" --profile minimal --no-self-update
if [[ ${#TARGETS[@]} -gt 0 ]]; then
  echo "==> rust targets: ${TARGETS[*]}"
  rustup target add --toolchain "$TOOLCHAIN" "${TARGETS[@]}"
fi

if [[ "$WEB" -eq 1 ]]; then
  if [[ "$(wasm-pack --version 2>/dev/null)" != "wasm-pack $WASM_PACK_VERSION" ]]; then
    echo "==> cargo install wasm-pack $WASM_PACK_VERSION"
    rustup run "$TOOLCHAIN" cargo install wasm-pack --locked --version "$WASM_PACK_VERSION"
  fi
  echo "==> $(wasm-pack --version)"
fi

if [[ -z "${PROTOC:-}" ]] && ! command -v protoc >/dev/null 2>&1; then
  cat >&2 <<'HINT'
protoc not found. Install it, or point PROTOC at the binary:
  Debian/Ubuntu: sudo apt-get install protobuf-compiler
  macOS:         brew install protobuf
  Windows:       choco install protoc
HINT
  exit 1
fi
echo "==> protoc $("${PROTOC:-protoc}" --version)"
