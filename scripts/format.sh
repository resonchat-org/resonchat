#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Rewrite package imports, sort directives and format Dart sources.
#   ./scripts/format.sh
#   ./scripts/format.sh vendor/matrix-dart-sdk

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
config="$root/app/.dart_tool/package_config.json"

usage() {
  echo "Usage: $0 [vendor/<repository>]" >&2
  exit 64
}

if (( $# == 0 )); then
  cd "$root/app"
  dart --packages="$config" "$here/sort_imports.dart"
  dart format lib test integration_test tool "$here/sort_imports.dart"
  exit
fi

(( $# == 1 )) || usage
target="${1%/}"
[[ "$target" =~ ^vendor/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$ ]] || usage
cd "$root"
[[ -d "$target" && ! -L "$target" && -e "$target/.git" ]] || usage
cd "$target"

# Include new files but skip ignored build outputs and nested submodules.
files=()
while IFS= read -r -d '' file; do
  [[ -f "$file" && ! -L "$file" ]] || continue
  files+=("./$file")
done < <(git ls-files -z --cached --others --exclude-standard -- '*.dart')
if (( ${#files[@]} == 0 )); then
  echo "No Dart sources in $target" >&2
  exit 1
fi
dart --packages="$config" "$here/sort_imports.dart" "${files[@]}"
dart format "${files[@]}"
