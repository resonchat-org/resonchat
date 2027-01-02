#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
set -euo pipefail

planner="$(cd "$(dirname "$0")" && pwd)/plan_nightly.sh"
tmp="$(mktemp -d)"
trap 'rm -rf -- "${tmp:?}"' EXIT
cd "$tmp"
git init -q
git config user.name Nightly
git config user.email nightly@example.invalid
git config commit.gpgsign false
git config tag.gpgsign false
mkdir app
echo "version: 0.0.8+10" > app/pubspec.yaml
git add app
git commit -qm initial

export GITHUB_OUTPUT="$tmp/output" GITHUB_STEP_SUMMARY="$tmp/summary"
export GITHUB_RUN_NUMBER=1
plan() {
  : > "$GITHUB_OUTPUT"
  GITHUB_EVENT_NAME="$1" "$planner" "${2:-2027-01-02}"
  ((++GITHUB_RUN_NUMBER))
}

expect() {
  if ! grep -Fxq -- "$1" "$GITHUB_OUTPUT"; then
    echo "Expected $1 in nightly plan:" >&2
    cat "$GITHUB_OUTPUT" >&2
    exit 1
  fi
}

plan schedule 2027-01-01
expect should_build=false
plan schedule
expect should_build=true
expect tag=nightly-20270102
expect version=0.0.8-nightly.20270102
first_build=$(sed -n 's/^build_number=//p' "$GITHUB_OUTPUT")
git tag nightly-20270102

plan workflow_dispatch
expect should_build=false
echo docs > README.md
git add README.md
git commit -qm docs
plan workflow_dispatch
expect should_build=false

echo fix > app/code
git add app
git commit -qm fix
plan schedule
expect should_build=false
plan workflow_dispatch
expect should_build=true
expect tag=nightly-20270102.2
expect version=0.0.8-nightly.20270102.2
expect "title=Nightly 2027-01-02 (2)"
second_build=$(sed -n 's/^build_number=//p' "$GITHUB_OUTPUT")
(( second_build > first_build && second_build <= 65535 ))
git tag nightly-20270102.2

plan workflow_dispatch
expect should_build=false
echo more >> app/code
git commit -qam more
plan workflow_dispatch
expect should_build=true
expect tag=nightly-20270102.3
expect "### Changes since previous nightly nightly-20270102.2"

# Tags outside main still reserve names but cannot be the changelog baseline.
git tag nightly-20270102.10 "$(git commit-tree HEAD^{tree} -m unrelated)"
plan workflow_dispatch
expect should_build=true
expect tag=nightly-20270102.11
expect "### Changes since previous nightly nightly-20270102.2"

plan workflow_dispatch 2027-01-03
expect should_build=true
expect tag=nightly-20270103
