#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Build an x86_64 Flatpak bundle from the Flutter Linux release bundle.
#
# Usage (from repo root):
#   ./scripts/build_flatpak.sh              # flutter build linux --release + pack
#   ./scripts/build_flatpak.sh --skip-build # pack an existing release bundle
#
# Requires flatpak-builder and the org.gnome.Sdk//50 / org.gnome.Platform//50
# runtimes from Flathub. Output: app/build/resonchat-<version>-x86_64.flatpak

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
APP="$(cd "$REPO/app" && pwd)"
# shellcheck source=version.sh
source "$HERE/version.sh"
cd "$APP"

SKIP_BUILD=0
for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=1 ;;
    -h|--help)
      sed -n '2,12p' "$HERE/$(basename "$0")" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

if ! command -v flatpak-builder >/dev/null 2>&1; then
  echo "flatpak-builder is required to build the Flatpak bundle" >&2
  exit 1
fi
if ! command -v flatpak >/dev/null 2>&1; then
  echo "flatpak is required to build the Flatpak bundle" >&2
  exit 1
fi
if ! flatpak info org.gnome.Sdk//50 >/dev/null 2>&1 &&
  ! flatpak info --user org.gnome.Sdk//50 >/dev/null 2>&1; then
  cat >&2 <<'HINT'
Flatpak runtimes are missing. Install them from Flathub first:
  flatpak remote-add --user --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
  flatpak install --user flathub org.gnome.Platform//50 org.gnome.Sdk//50
HINT
  exit 1
fi

VERSION="$(resonchat_app_version pubspec.yaml)"
if [ -z "$VERSION" ]; then
  echo "could not read version from pubspec.yaml" >&2
  exit 1
fi

MANIFEST="linux/flatpak/org.resonchat.resonchat.yml"
BUILD_DIR="build/flatpak-build"
REPO_DIR="build/flatpak-repo"
STATE_DIR="build/flatpak-state"
BUNDLE="build/linux/x64/release/bundle"
OUTPUT="build/resonchat-${VERSION}-x86_64.flatpak"

if [ "$SKIP_BUILD" -eq 0 ]; then
  FLUTTER_VERSION_ARGS=()
  if [[ -n "${RESONCHAT_BUILD_NAME:-}" ]]; then
    FLUTTER_VERSION_ARGS+=(--build-name "$RESONCHAT_BUILD_NAME")
  fi
  if [[ -n "${RESONCHAT_BUILD_NUMBER:-}" ]]; then
    FLUTTER_VERSION_ARGS+=(--build-number "$RESONCHAT_BUILD_NUMBER")
  fi
  python3 tool/generate_emoji.py
  echo "==> flutter build linux --release (x64)"
  flutter config --enable-linux-desktop >/dev/null 2>&1 || true
  flutter build linux --release --target-platform linux-x64 \
    ${FLUTTER_VERSION_ARGS[@]+"${FLUTTER_VERSION_ARGS[@]}"}
fi

if [ ! -x "${BUNDLE}/resonchat" ]; then
  echo "release bundle missing at ${BUNDLE}/resonchat (run without --skip-build)" >&2
  exit 1
fi

echo "==> building Flatpak"
rm -rf "$BUILD_DIR" "$REPO_DIR" "$STATE_DIR" "$OUTPUT"
flatpak-builder \
  --force-clean \
  --disable-rofiles-fuse \
  --state-dir="$STATE_DIR" \
  --repo="$REPO_DIR" \
  "$BUILD_DIR" \
  "$MANIFEST"

echo "==> packing ${OUTPUT}"
flatpak build-bundle \
  --runtime-repo=https://flathub.org/repo/flathub.flatpakrepo \
  "$REPO_DIR" \
  "$OUTPUT" \
  org.resonchat.resonchat

echo "    → ${APP}/${OUTPUT}"
echo "    install: flatpak install --user --reinstall --bundle ${OUTPUT}"
