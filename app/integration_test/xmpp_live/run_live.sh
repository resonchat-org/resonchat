#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Opt-in runner for the live XMPP two-party and ten-person suites.
#
# Local checks never touch credentials or the network. A live run requires
# RESONCHAT_XMPP_LIVE=1 and targets only the isolated test server described in
# README.md; the password is read from the environment or a protected test
# accounts file and is never printed or placed on a command line.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app_dir="$(cd "$here/../.." && pwd)"
repo_dir="$(cd "$app_dir/.." && pwd)"

usage() {
  cat <<'TXT'
Usage:
  run_live.sh --check
      Local only: pure logic/fixture tests, static analysis and format check.
      No credentials and no network.
  run_live.sh two-party|group|all
      Explicitly opted-in live run. Set RESONCHAT_XMPP_LIVE=1 first.

Live environment:
  RESONCHAT_XMPP_LIVE=1                required explicit opt-in
  RESONCHAT_XMPP_LIVE_DOMAIN           target JID domain (default resonchat.test)
  RESONCHAT_XMPP_TEST_PASSWORD         shared password for the test accounts
    or RESONCHAT_XMPP_ACCOUNTS_FILE     tab-separated jid/password test file;
                                        read by this script, never printed
  RESONCHAT_XMPP_LIVE_TWO_ACCOUNTS     default test11,test12
  RESONCHAT_XMPP_LIVE_GROUP_ACCOUNTS   default test11..test20
  RESONCHAT_XMPP_LIVE_STATE            disposable client-state directory
                                       (default /tmp/resonchat-xmpp-live/<domain>)
  RESONCHAT_XMPP_LIVE_RUN              optional stable run label
  RESONCHAT_XMPP_LIVE_TIMEOUT          bounded wait seconds (default 90)
  RESONCHAT_XMPP_LIVE_OBSERVE          observation window seconds (default 10)
  RESONCHAT_XMPP_LIVE_OUTER_TIMEOUT    per-file process timeout (default 1200)

A domain outside the reserved/loopback test names also requires
RESONCHAT_XMPP_LIVE_ALLOW_REMOTE=1 and explicit authorization for that server.
The runner never resets or reconfigures the server; it only removes the room
and bookmarks created by its own run. See README.md for scope and known gaps.
TXT
}

mode="${1:-}"
case "$mode" in
  -h|--help)
    usage
    exit 0
    ;;
  --check|two-party|group|all)
    ;;
  '')
    usage >&2
    exit 2
    ;;
  *)
    echo "ERROR: unknown mode '$mode'" >&2
    usage >&2
    exit 2
    ;;
esac

# Match the project toolchain when available.
if [[ -f "$repo_dir/.tooling/env.sh" ]]; then
  # shellcheck disable=SC1091
  source "$repo_dir/.tooling/env.sh"
fi

if [[ "$mode" == "--check" ]]; then
  cd "$app_dir"
  echo "[xmpp-live] local checks: pure logic/fixtures, analysis, format"
  bash -n "$here/run_live.sh"
  dart test integration_test/xmpp_live/local/xmpp_live_logic_test.dart
  dart analyze integration_test/xmpp_live
  dart format --output=none --set-exit-if-changed integration_test/xmpp_live
  echo "[xmpp-live] local checks passed"
  exit 0
fi

# --- explicit opt-in and target selection ----------------------------------

if [[ "${RESONCHAT_XMPP_LIVE:-}" != "1" ]]; then
  echo "ERROR: explicit opt-in missing: set RESONCHAT_XMPP_LIVE=1" >&2
  echo "       No credential is read and no network is used without it." >&2
  usage >&2
  exit 2
fi

domain="${RESONCHAT_XMPP_LIVE_DOMAIN:-resonchat.test}"
two_accounts="${RESONCHAT_XMPP_LIVE_TWO_ACCOUNTS:-test11,test12}"
group_accounts="${RESONCHAT_XMPP_LIVE_GROUP_ACCOUNTS:-test11,test12,test13,test14,test15,test16,test17,test18,test19,test20}"

required_accounts=""
if [[ "$mode" == "two-party" || "$mode" == "all" ]]; then
  required_accounts+="${two_accounts},"
fi
if [[ "$mode" == "group" || "$mode" == "all" ]]; then
  required_accounts+="${group_accounts},"
fi
required_accounts="${required_accounts%,}"

# Reads the shared test password for the required accounts without echoing it.
# The accounts file is expected to be a tab-separated table with a `jid`
# header, the bare JID in column 1 and the password in column 2.
read_accounts_password() {
  local file="$1" dom="$2" list="$3"
  awk -F'\t' -v dom="$dom" -v list="$list" '
    BEGIN {
      n = split(list, arr, ",");
      for (i = 1; i <= n; i++) if (arr[i] != "") want[arr[i] "@" dom] = 1;
    }
    NR == 1 && $1 == "jid" { next }
    {
      jid = $1; pw = $2;
      if (jid in want) {
        seen[jid] = 1;
        if (pw == "") { empty = 1 }
        else if (!have) { have = 1; password = pw }
        else if (password != pw) { mismatch = 1 }
      }
    }
    END {
      for (jid in want) {
        if (!(jid in seen)) {
          print "required test account missing from accounts file" > "/dev/stderr";
          exit 3
        }
      }
      if (empty) {
        print "empty password in accounts file" > "/dev/stderr";
        exit 4
      }
      if (mismatch) {
        print "required test accounts do not share one password" > "/dev/stderr";
        exit 5
      }
      if (!have) {
        print "no matching test accounts in accounts file" > "/dev/stderr";
        exit 6
      }
      printf "%s", password;
    }' "$file"
}

password_source="environment"
if [[ -z "${RESONCHAT_XMPP_TEST_PASSWORD:-}" ]]; then
  accounts_file="${RESONCHAT_XMPP_ACCOUNTS_FILE:-}"
  if [[ -z "$accounts_file" ]]; then
    echo "ERROR: set RESONCHAT_XMPP_TEST_PASSWORD or RESONCHAT_XMPP_ACCOUNTS_FILE" >&2
    exit 3
  fi
  if [[ ! -r "$accounts_file" ]]; then
    echo "ERROR: test accounts file is not readable" >&2
    exit 3
  fi
  if ! extracted="$(read_accounts_password "$accounts_file" "$domain" "$required_accounts")"; then
    echo "ERROR: could not read the required test accounts from the accounts file" >&2
    exit 3
  fi
  export RESONCHAT_XMPP_TEST_PASSWORD="$extracted"
  unset extracted
  password_source="accounts_file"
fi

# --- disposable client state and run label ---------------------------------

state_dir="${RESONCHAT_XMPP_LIVE_STATE:-/tmp/resonchat-xmpp-live/$domain}"
mkdir -p "$state_dir"
run_id="${RESONCHAT_XMPP_LIVE_RUN:-$(date -u +%Y%m%dT%H%M%SZ)-$$}"

# --- native PQ library used by omemo_pq in a headless Linux integration run --

if [[ -z "${OMEMO_PQ_LIBRARY:-}" ]]; then
  for candidate in \
    "$repo_dir/vendor/pq-omemo-2/dart/rust/target/x86_64-unknown-linux-gnu/release/libomemo_pq_frb.so" \
    "$app_dir/.dart_tool/lib/libomemo_pq_frb.so" \
    "$app_dir/rust/target/release/libomemo_pq_frb.so" \
    "$app_dir/build/native_assets/linux/libomemo_pq_frb.so"; do
    if [[ -f "$candidate" ]]; then
      export OMEMO_PQ_LIBRARY="$candidate"
      break
    fi
  done
fi
if [[ -z "${OMEMO_PQ_LIBRARY:-}" || ! -f "$OMEMO_PQ_LIBRARY" ]]; then
  echo "ERROR: omemo_pq native library not found; set OMEMO_PQ_LIBRARY" >&2
  exit 4
fi

if ! command -v flutter >/dev/null 2>&1; then
  echo "ERROR: flutter is not on PATH (source .tooling/env.sh)" >&2
  exit 4
fi

virtual_display=()
if [[ -z "${DISPLAY:-}" ]]; then
  if command -v xvfb-run >/dev/null 2>&1; then
    virtual_display=(xvfb-run -a -s "-screen 0 1280x1024x24")
  else
    echo "ERROR: no DISPLAY and xvfb-run is unavailable" >&2
    exit 4
  fi
fi

export RESONCHAT_XMPP_LIVE=1
export RESONCHAT_XMPP_LIVE_DOMAIN="$domain"
export RESONCHAT_XMPP_LIVE_TWO_ACCOUNTS="$two_accounts"
export RESONCHAT_XMPP_LIVE_GROUP_ACCOUNTS="$group_accounts"
export RESONCHAT_XMPP_LIVE_STATE="$state_dir"
export RESONCHAT_XMPP_LIVE_RUN="$run_id"
export RESONCHAT_XMPP_LIVE_TIMEOUT="${RESONCHAT_XMPP_LIVE_TIMEOUT:-90}"
export RESONCHAT_XMPP_LIVE_OBSERVE="${RESONCHAT_XMPP_LIVE_OBSERVE:-10}"

echo "[xmpp-live] opt-in=1 mode=$mode domain=$domain run=$run_id"
echo "[xmpp-live] accounts two=$two_accounts"
echo "[xmpp-live] accounts group=$group_accounts"
echo "[xmpp-live] password source=$password_source (value never printed)"
echo "[xmpp-live] state dir=$state_dir"
echo "[xmpp-live] native PQ library=present"

cd "$app_dir"

# Runs one live test file under a virtual display and a hard outer timeout.
run_test() {
  local file="$1"
  local outer="${RESONCHAT_XMPP_LIVE_OUTER_TIMEOUT:-1200}"
  local cmd=(timeout "$outer")
  if ((${#virtual_display[@]})); then
    cmd+=("${virtual_display[@]}")
  fi
  cmd+=(flutter test --no-pub "$file")
  echo "[xmpp-live] starting $file"
  local status=0
  "${cmd[@]}" || status=$?
  if [[ $status -ne 0 ]]; then
    echo "[xmpp-live] FAILED $file (exit $status)" >&2
    return "$status"
  fi
  echo "[xmpp-live] PASSED $file"
  return 0
}

status=0
case "$mode" in
  two-party)
    run_test integration_test/xmpp_live/two_party_live_test.dart || status=$?
    ;;
  group)
    run_test integration_test/xmpp_live/group_live_test.dart || status=$?
    ;;
  all)
    run_test integration_test/xmpp_live/two_party_live_test.dart || status=$?
    if [[ $status -eq 0 ]]; then
      run_test integration_test/xmpp_live/group_live_test.dart || status=$?
    fi
    ;;
esac

if [[ $status -eq 0 ]]; then
  echo "[xmpp-live] live run complete: $mode (run=$run_id)"
else
  echo "[xmpp-live] live run failed: $mode (run=$run_id)" >&2
fi
exit "$status"
