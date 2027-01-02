#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Decide which nightly to publish from the checked-out commit and tags.
set -euo pipefail
export TZ=Asia/Shanghai
source "$(dirname "$0")/version.sh"

date_display="${1:-$(date +%F)}"
date_tag="${date_display//-/}"
today="nightly-${date_tag}"
tag="$today"
title="Nightly ${date_display}"

# A day-of-month cron step would restart the cadence each month.
day_index=$(( ($(date -d "${date_display} 00:00:00" +%s) - $(date -d '2020-01-01 00:00:00' +%s)) / 86400 ))
if [[ "$GITHUB_EVENT_NAME" == schedule ]] && (( day_index % 2 != 0 )); then
  echo "should_build=false" >> "$GITHUB_OUTPUT"
  echo "Skipping ${date_display} on the alternate-day schedule." >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi

# A manual build with new code must not overwrite a partially published nightly.
if [[ "$GITHUB_EVENT_NAME" == workflow_dispatch ]]; then
  for candidate in $(git tag --list "$today" "$today.*" --sort=-version:refname); do
    [[ "$candidate" =~ ^${today}(\.([1-9][0-9]*))?$ ]] || continue
    revision=$(( ${BASH_REMATCH[2]:-1} + 1 ))
    tag="${today}.${revision}"
    title+=" (${revision})"
    break
  done
fi

base_version="$(resonchat_pubspec_version app/pubspec.yaml)"
if [[ -z "$base_version" ]]; then
  echo "could not read version from app/pubspec.yaml" >&2
  exit 1
fi
version="${base_version}-nightly.${tag#nightly-}"
# Keep Android version codes increasing even for builds on the same day.
# The Windows FILEVERSION build component must fit in 16 bits.
build_number=$((20000 + day_index + GITHUB_RUN_NUMBER))
if (( build_number > 65535 )); then
  echo "nightly build number exceeds Windows FILEVERSION limit" >&2
  exit 1
fi

head_sha="$(git rev-parse HEAD)"
short_sha="${head_sha:0:7}"

previous_tag=""
for candidate in $(git tag --list 'nightly-*' --sort=-version:refname); do
  if git merge-base --is-ancestor "${candidate}^{commit}" "$head_sha"; then
    previous_tag="$candidate"
    break
  fi
done

baseline_ref=""
baseline_kind="repository start"
if [[ -n "$previous_tag" ]]; then
  baseline_ref="$(git rev-list -n 1 "$previous_tag")"
  baseline_kind="previous nightly ${previous_tag}"
else
  for candidate in $(git tag --list '[0-9]*' --sort=-version:refname); do
    if [[ "$candidate" =~ ^[0-9]+\.[0-9]+\.[0-9]+([+~-].*)?$ ]] &&
      git merge-base --is-ancestor "${candidate}^{commit}" "$head_sha"; then
      baseline_ref="$(git rev-list -n 1 "$candidate")"
      baseline_kind="latest release ${candidate}"
      break
    fi
  done
fi

should_build=true
reason="new code commits since ${baseline_kind}"
if git rev-parse -q --verify "refs/tags/${tag}" >/dev/null; then
  should_build=false
  reason="nightly tag ${tag} already exists"
elif [[ -n "$baseline_ref" ]]; then
  if [[ "$baseline_ref" == "$head_sha" ]]; then
    should_build=false
    reason="no new commits since ${baseline_kind}"
  else
    code_changes="$(
      git diff --name-only "$baseline_ref" "$head_sha" |
        grep -Ev '^(docs/|.*\.md$|LICENSE$)' || true
    )"
    if [[ -z "$code_changes" ]]; then
      should_build=false
      reason="only documentation changes since ${baseline_kind}"
    fi
  fi
fi

if [[ -n "$baseline_ref" ]]; then
  commits="$(git log --format='- `%h` %s' "${baseline_ref}..${head_sha}")"
else
  commits="$(git log -20 --format='- `%h` %s' "$head_sha")"
fi
if [[ -z "$commits" ]]; then
  commits="- No commit details available."
fi

notes="Automated nightly test build for ${date_display} from \`main\` at \`${short_sha}\`.

This pre-release is for testing and may be unstable. Android APKs use the debug signing key; Windows portable executables and Flatpak bundles are unsigned.

### Changes since ${baseline_kind}
${commits}"

{
  echo "should_build=${should_build}"
  echo "tag=${tag}"
  echo "title=${title}"
  echo "version=${version}"
  echo "build_number=${build_number}"
  echo "notes<<RESONCHAT_NIGHTLY_NOTES"
  printf '%s\n' "$notes"
  echo "RESONCHAT_NIGHTLY_NOTES"
} >> "$GITHUB_OUTPUT"

echo "- should_build: \`${should_build}\` (${reason})" >> "$GITHUB_STEP_SUMMARY"
echo "- tag: \`${tag}\`" >> "$GITHUB_STEP_SUMMARY"
echo "- version: \`${version}\` (build ${build_number})" >> "$GITHUB_STEP_SUMMARY"
