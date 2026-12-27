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
  target=app
  sources=('lib/*.dart' 'test/*.dart' 'integration_test/*.dart' 'tool/*.dart')
else
  (( $# == 1 )) || usage
  target="${1%/}"
  [[ "$target" =~ ^vendor/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$ ]] || usage
  [[ -d "$root/$target" && ! -L "$root/$target" && -e "$root/$target/.git" ]] || usage
  sources=('*.dart')
fi
cd "$root/$target"

# Both tools must skip tracked generator output as well as ignored build files.
for dir in generated .generated gen .dart_tool build; do
  sources+=(":(exclude,glob)**/$dir/**")
done
if [[ "$target" == vendor/pq-omemo-2 ]]; then
  sources+=(':(exclude)dart/lib/src/rust/**')
fi
files=()
while IFS= read -r -d '' file; do
  [[ -f "$file" && ! -L "$file" ]] || continue
  files+=("./$file")
done < <(git ls-files -z --cached --others --exclude-standard -- "${sources[@]}")
if (( ${#files[@]} == 0 )); then
  echo "No Dart sources in $target" >&2
  exit 1
fi
dart --packages="$config" "$here/sort_imports.dart" "${files[@]}"
if [[ "$target" == app ]]; then
  files+=("$here/sort_imports.dart")
fi
dart format "${files[@]}"
