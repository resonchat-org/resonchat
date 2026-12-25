#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Shared version helpers for packaging scripts. Source this file instead of
# executing it.
#
# RESONCHAT_BUILD_NAME and RESONCHAT_BUILD_NUMBER override the pubspec version
# for test channels such as nightly builds. When unset, scripts keep using the
# pubspec version unchanged.

resonchat_pubspec_version() {
  local pubspec="${1:?pubspec path required}"
  sed -n 's/^version: *\([^+ ]*\).*/\1/p' "$pubspec" | head -1
}

resonchat_app_version() {
  local pubspec="${1:?pubspec path required}"
  if [[ -n "${RESONCHAT_BUILD_NAME:-}" ]]; then
    printf '%s\n' "$RESONCHAT_BUILD_NAME"
  else
    resonchat_pubspec_version "$pubspec"
  fi
}
