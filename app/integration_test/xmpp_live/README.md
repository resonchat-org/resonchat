# Live XMPP integration scenarios

Two real-client scenarios against an explicitly authorized XMPP test server:

- **`two_party_live_test.dart`** — two dedicated accounts establish mutual
  presence trust, publish and resolve both OMEMO tracks, and exchange online
  warm-up messages in both directions. A second, archive-only installation of
  the receiver account is then registered, and the receiver goes offline while
  the sender queues one new classic OMEMO and one new PQ OMEMO message. The
  primary receiver reconnects; both new messages must decrypt on their
  requested track and must still exist exactly once after an observation
  window. The test reports separately whether each message was opened by the
  server's offline-store delivery or by account MAM archive catch-up, and the
  archive-only installation (which never receives a live copy) must ingest and
  decrypt both from the account archive. A successful MAM query or capability
  discovery is never counted as decryption.
- **`group_live_test.dart`** — ten distinct test accounts join one room created
  for the run. Online members must store public room messages exactly once;
  three members go offline, the other seven receive a new message live, and
  the three recover it exactly once through room archive catch-up after
  reconnecting (the earlier message is replayed by the archive and must not
  duplicate). A room private message and its reply must reach only the two
  endpoints.

Everything is opt-in. Nothing here contains credentials, registers accounts,
resets the server, or connects to a production endpoint.

## Files

| File | Purpose |
| --- | --- |
| `run_live.sh` | Local checks and opt-in live runner. Parses test credentials without printing them. |
| `xmpp_live_plan.dart` | Pure Dart: opt-in gating, account/domain validation, markers, evidence rules. |
| `xmpp_live_support.dart` | Real ResonChat session harness (`XmppProtocol` → `XmppSession` → inbound/messaging/archive/MUC), isolated client state, checks, cleanup. |
| `two_party_live_test.dart` | Live two-party classic OMEMO + PQ offline decrypt/dedup scenario. |
| `group_live_test.dart` | Live ten-person room online/offline catch-up and private-routing scenario. |
| `local/xmpp_live_logic_test.dart` | Pure logic and fixture checks (no Flutter binding, credentials or sockets). |
| `fixtures/*.json` | Synthetic expected rows/inbound events for the pure checks. |

The scenarios drive the actual app pipeline: `XmppProtocol.openSession` builds
the real `XmppService` (OMEMO/PQ stores, trust, archive, MUC membership),
outbound sends use `XmppSession.messaging(...).sendText(...)`, inbound storage
goes through the real inbound sink, and group membership uses the app's room
creation/invitation/join and private-recipient resolution. They are not
generic XMPP packet probes.

## Safety and opt-in

A live run requires **`RESONCHAT_XMPP_LIVE=1`** in the environment. The tests
also require:

| Variable | Meaning |
| --- | --- |
| `RESONCHAT_XMPP_LIVE_DOMAIN` | Test server JID domain. Default in the runner: `resonchat.test`. |
| `RESONCHAT_XMPP_TEST_PASSWORD` | Shared test-account password. Never printed or stored. |
| `RESONCHAT_XMPP_ACCOUNTS_FILE` | Runner-only alternative: protected tab-separated test accounts file. |
| `RESONCHAT_XMPP_LIVE_TWO_ACCOUNTS` | Two comma-separated bare localparts. Default: `test11,test12`. |
| `RESONCHAT_XMPP_LIVE_GROUP_ACCOUNTS` | Ten comma-separated bare localparts. Default: `test11..test20`. |
| `RESONCHAT_XMPP_LIVE_STATE` | Disposable client-state directory. Runner default: `/tmp/resonchat-xmpp-live/<domain>`. |
| `RESONCHAT_XMPP_LIVE_RUN` | Optional run label. Used in markers and the room title. Must be unique per run when reusing the same client state; the default is a UTC timestamp + PID. |
| `RESONCHAT_XMPP_LIVE_TIMEOUT` | Per-wait bound in seconds (default 90, allowed 10..300). |
| `RESONCHAT_XMPP_LIVE_OBSERVE` | Observation window in seconds (default 10, allowed 1..60). |
| `RESONCHAT_XMPP_LIVE_OUTER_TIMEOUT` | Runner-only per-file process timeout in seconds (default 1200). |

Only reserved/loopback test domains (`resonchat.test`, `localhost`, `*.test`,
`*.localhost`) are accepted by default. Any other domain additionally requires
`RESONCHAT_XMPP_LIVE_ALLOW_REMOTE=1` and explicit authorization for that
server. The runner never starts, reconfigures or resets the server.

Without `RESONCHAT_XMPP_LIVE=1`:

- `run_live.sh` exits with a usage error before reading credentials or
  connecting.
- Running a `*_live_test.dart` file directly reports an explicit **SKIP** with
  the opt-in reason. It still builds the Linux test app, but performs no
  network or credential access and does not report success as a pass.

### Credentials

Preferred: point the runner at the protected test-server accounts file:

```bash
export RESONCHAT_XMPP_LIVE=1
export RESONCHAT_XMPP_ACCOUNTS_FILE=/path/to/protected-test-accounts.tsv
./app/integration_test/xmpp_live/run_live.sh all
```

The runner reads the password for the required accounts with `awk` into an
environment variable, verifies that the accounts exist and share one password,
and never prints it or puts it on a command line. Alternatively export
`RESONCHAT_XMPP_TEST_PASSWORD` from a secret manager; avoid typing it inline in
shell history.

The tests never save the password in the repository, logs, exception text or
test state. `LiveRunConfig.toString()` redacts it.

## Prerequisites for the live run

1. The repository toolchain: `source .tooling/env.sh` (the runner does this
   automatically when `.tooling/env.sh` exists).
2. The isolated local Prosody test server is running (for example `xmpp-ctl
   status`) with the reserved test accounts. The default approved accounts are
   `test11`–`test20`, which are dedicated to these scenarios.
3. `resonchat.test` resolves to loopback and the local CA is trusted.
4. The native `omemo_pq` library. The runner locates the host build under
   `vendor/pq-omemo-2/dart/rust/target/x86_64-unknown-linux-gnu/release/libomemo_pq_frb.so`
   or expects `OMEMO_PQ_LIBRARY` to point at it. Without it, PQ initialisation
   fails and the tests report that failure; they do not fall back to plaintext.
5. A Linux desktop Flutter target plus `xvfb-run` when no display is available
   (the runner wraps itself in Xvfb automatically).

## Running

Local checks (no credentials, no network):

```bash
./app/integration_test/xmpp_live/run_live.sh --check
```

This runs `bash -n`, the pure logic/fixture tests under
`local/xmpp_live_logic_test.dart`, `dart analyze integration_test/xmpp_live`,
and `dart format --set-exit-if-changed`.

Live runs:

```bash
# two-party classic OMEMO + PQ first
RESONCHAT_XMPP_LIVE=1 RESONCHAT_XMPP_ACCOUNTS_FILE=/path/to/protected-test-accounts.tsv \
  ./app/integration_test/xmpp_live/run_live.sh two-party

# ten-person room
RESONCHAT_XMPP_LIVE=1 RESONCHAT_XMPP_ACCOUNTS_FILE=/path/to/protected-test-accounts.tsv \
  ./app/integration_test/xmpp_live/run_live.sh group

# both, two-party first
RESONCHAT_XMPP_LIVE=1 RESONCHAT_XMPP_ACCOUNTS_FILE=/path/to/protected-test-accounts.tsv \
  ./app/integration_test/xmpp_live/run_live.sh all
```

Useful overrides:

```bash
# Shorter observation window. Use a NEW run label if you set one explicitly;
# reusing a label with the same state directory would collide with earlier
# marker rows and fail the exactly-once checks.
RESONCHAT_XMPP_LIVE_RUN=manual-$(date -u +%Y%m%dT%H%M%SZ) \
RESONCHAT_XMPP_LIVE_OBSERVE=5 \
  ./app/integration_test/xmpp_live/run_live.sh two-party
```

The default run label (UTC timestamp + PID) is unique per invocation and is
reused by both files of an `all` run; markers also carry their message kind, so
the two-party and group tests never share marker strings.

The runner prints configuration (never the password), test output and a
`[xmpp-live] SUMMARY` line. Exit code is non-zero if any check failed or a test
process timed out.

## What each scenario verifies

### Two-party (`two_party_live_test.dart`)

1. Both accounts connect, bootstrap OMEMO/PQ devices and complete a mutual
   roster subscription, confirmed by roster `subscription == both` and live
   presence in both directions.
2. `prepareEncryptedSend` resolves usable recipients on **both** OMEMO and PQ
   in both directions (blind-trust policy of the real trust store).
3. Online warm-up messages on classic OMEMO and PQ, in both directions, are
   stored on the peer as decrypted rows on the expected track.
4. After the warm-ups, a second installation of the receiver account
   (`<account>-archive` local slot, separate database and separated OMEMO/PQ
   device) connects, publishes its devices on the receiver's PEP lists, and is
   verified to be discoverable by the sender. It then disconnects. It is
   registered after the warm-ups on purpose: the two offline messages are the
   first classic and PQ messages addressed to it (the warm-ups were encrypted
   before it existed), and it stays offline until the final phase.
5. The primary receiver disconnects. Both receiver sessions are confirmed
   disconnected (the presence observation is supplementary because a second
   installation can leave a stale presence resource; no failure or pass is
   based on that lag). The sender queues one new classic and one new PQ
   message. The sender's rows carry `OM`/`PQ` with trust suffix (never `NO`),
   and both receiver databases still have no copy.
6. The primary receiver reconnects and runs the normal login/bootstrap path.
   The test requires the durable account MAM catch-up cursor to advance and
   records the archive event shape (counts, catch-up, failed, body-present,
   tracks and bare sources; never bodies or credentials). For each new
   message it requires a **decrypted** event with the marker body on the
   expected track, from one of:
   - `live`: server offline-store delivery on reconnect, or
   - `archive`: account MAM catch-up (`fromArchive && catchUp`).

   It reports both paths separately and the first path that opened the message.
   A query that only advances the cursor, a discovery result, or a failed
   archive replay with an empty body does **not** count as decryption. Whatever
   the source, the receiver row must be incoming, decrypted, on the requested
   track, and no `error:*` row may exist for a current marker. Archive replay of
   a classic message already opened live can fail decryption; PQ duplicates are
   ignored by duplicate handling. That is reported as a skip for that path, not
   as a successful archive decrypt.
7. The archive-only installation reconnects after the offline queue has been
   drained by the primary receiver and while no new messages are sent. It must
   verify:
   - its account MAM cursor advanced;
   - catch-up events carried the decoded body on the expected track for both
     classic and PQ;
   - no live event for either message was seen;
   - each message was stored once, incoming, decrypted, from the sender, on the
     expected track.

   This is the positive evidence for real archive ingestion and decryption:
   the archive is the only possible source for that installation.
8. After a configurable observation window (`RESONCHAT_XMPP_LIVE_OBSERVE`,
   default 10 s), each of the six run markers (four warm-up + two offline) must
   be stored exactly once on **each** primary end with the expected track, and
   the two offline markers exactly once on the archive-only end. This catches
   replay/offline-store + archive duplication and own-copy duplication.

Observed in the final re-verification run on the local isolated Prosody
(2026-12-31 UTC, `verify-archive-4`): **57 passed, 0 failed, 3 explicit
SKIPs**.

- Account MAM query: passed for the primary receiver and the archive-only
  installation (durable cursors advanced). Primary reconnect produced
  `archive events=4 catchUp=4 failed=2 body=2 tracks=OM/PQ` (two failed replay
  events and two decoded messages; sources were the two test accounts).
- Primary receiver: both new messages were decrypted first through **account
  archive catch-up** (`firstPath=archive`, body present, classic `OM`, PQ `PQ`)
  and stored once. The optional live offline-store decryption path was not
  observed on this reconnect, so two SKIPs record that fact and the archive
  shape; the archive path passed.
- Archive-only receiver: two catch-up events, no live events, both classic and
  PQ decoded on the expected tracks, each stored once. `firstPath=archive`.
- Third SKIP: "A observes the receiver account offline in presence". Both
  receiver sessions were confirmed disconnected; A still showed a cached
  presence resource for the second installation. Offline delivery is gated on
  the disconnected session states and the absent rows, not on that stale
  presence cache.
- Earlier re-verification runs in the same session produced live-first
  decryption for primary offline messages (the primary opened them live before
  the archive replay, so archive replay then reported failed/empty or was
  ignored). The harness therefore reports the actual source per run instead of
  assuming which path wins. In all cases the decoded row, track, and
  exactly-once checks were required.
- The `failed=2` archive replay events in the final run were not counted as
  decryption. The archive-only installation's positive decode is what proves
  real archive ingestion for both tracks.

### Ten-person (`group_live_test.dart`)
### Ten-person (`group_live_test.dart`)

1. All ten distinct accounts connect and the first account creates a new
   private non-anonymous room through the app (`createGroup` with nine
   invitees). The room JID is generated by the app; the title is
   `xmpp-live-<run>`. Room-creation checks assert `created`, private
   non-anonymous policy, and successful invitations. The other nine accept the
   invitations and join. All ten clients must see ten online occupants with
   real JIDs before messaging starts.
2. **Online once**: one public room message is sent; all ten members must store
   exactly one plaintext public row (`mucRoute == groupchat`, `enc == NO`),
   with sender outgoing and everyone else incoming. After an observation
   window it must still be exactly one everywhere.
3. **Offline + archive catch-up**: three members disconnect and the seven
   online members observe exactly those seven online occupants. A second public
   message is sent. The seven online members must receive it live (not from
   archive) and store it once; the three offline members must have zero copies.
   The three reconnect (their bookmarks auto-join the room) and must recover
   the missed message via `roomCatchUp` events exactly once; the earlier
   message replayed by room MAM must not create a duplicate row. After an
   observation window both public markers must be exactly once on all ten
   clients.
4. **Private message and reply isolation**: the sender resolves the target's
   private recipient from room membership (real identity) and sends a room
   private message. The target must receive it once as an incoming row with a
   private route and correct sender; the sender has one outgoing private row;
   the other eight members must have zero copies. The target replies to the
   received private row without naming a recipient; the app must resolve the
   original sender and route the reply back privately. Both endpoints store the
   reply once with `replyTo` pointing at the original private message; the
   other eight members must still have zero copies. After an observation window
   the isolation and public-message counts are re-checked.

Observed on the local isolated Prosody (2026-12-31 UTC): 209 passed, 0 failed,
0 skipped. The room was destroyed and its bookmarks removed at teardown. The
group scenario was last run before the account-MAM discovery change and was
**not** rerun in the later re-verification pass because the re-verification was
stopped at a safe point; its room-archive path is independent of the account
MAM probe.

## Deliberate non-coverage and environment facts

- **Group encryption is not covered.** The room is private/non-anonymous (so
  the app could negotiate group encryption), but group encryption was not a
  required target for this suite and was not authorized/enabled here. Public
  room messages are sent explicitly on `Track.none` (the app's plaintext room
  path) and the private message/reply case verifies **routing isolation only**,
  not encryption. These results must not be read as group E2E encryption
  evidence. No unencrypted fallback is claimed for encrypted messages.
- **Direct account MAM is now exercised and verified**: the app probes the
  account bare JID plus the server domain for explicit MAM; the query advances
  the durable cursor, produces archive events, and the archive-only
  installation proves real ingestion/decryption for classic OMEMO and PQ.
  Query success alone is never treated as decryption.
- **Which path opens first is reported, not assumed.** On reconnect the server
  offline store and account MAM catch-up race. Whoever opens the ciphertext
  first stores the row; replay through the other path can fail (classic) or be
  ignored as a duplicate (PQ). The test records `firstPath`, per-path
  decryption, and the sanitized archive shape. A path not observed is a SKIP
  with that shape, never a silent pass.
- **Two-installation presence can lag.** The archive-only installation uses
  the same account JID on a separate resource. After both disconnect, the
  peer's presence cache may still show a resource; required offline evidence is
  the disconnected session state plus the receivers holding no row, not the
  presence cache.
- **Archive-only installation is disposable per run.** Its local state slot is
  deleted at the start of the run and it publishes a fresh test device. Stale
  test-device entries from earlier runs remain on the dedicated test account's
  PEP lists as test-account state; they are not removed in this pass and are
  not existing user resources.
- **Optional cases not implemented**: pinned-message interactions and
  disconnecting just before a send confirmation. The primary offline decrypt
  case is implemented first as requested.
- **No physical Android/other-server run** was performed here. The runner and
  safety checks are Linux desktop/Xvfb specific for the local validation.
- **Cleanup is narrow by design.** The group scenario only removes the room it
  created and the bookmarks pointing at it (through the app's destroy/retract
  APIs). Prosody keeps its normal destroyed-room tombstone (`destroyed` /
  `locked`) in the conference storage; it is no longer an active room and
  cannot be recreated by a non-admin. Dedicated test accounts keep their
  mutual roster subscriptions and published test devices in order to make
  repeat runs stable; no existing server resources, accounts or rooms are
  deleted or reset. Existing server rooms are never touched. If a run fails
  while some members are offline, their bookmarks cannot be retracted until
  they reconnect; the cleanup check reports whatever it could not remove
  rather than hiding it.
- **Test state is disposable.** Each account uses a plain per-account Drift
  database plus a file-backed test vault envelope and a mock keystore under
  the state directory. The real app data directory and host keystore are not
  used. Reusing the state directory keeps the same test device IDs across
  runs; deleting it (a local action only) makes the next run create fresh test
  devices and is not a server reset.

## Cleanup and troubleshooting

- Default client state: `/tmp/resonchat-xmpp-live/resonchat.test` (outside the
  repository, including when `.tooling/env.sh` is sourced). The runner prints
  the exact path. The archive-only slot `<account>-archive` is reset at the
  start of each two-party run; the primary slots keep test devices/state for
  repeat runs.
- Cleanup does not delete dedicated account state: roster subscriptions and
  published test devices (including stale archive-only devices from previous
  runs) remain on `test11`–`test20`. No active session, room or bookmark from
  this suite is left; the destroyed-room tombstones and stale devices are
  test-account state, not active resources.
- A failed run still attempts to destroy its own room and close sessions. If
  the owner could not reconnect, the cleanup check fails and reports exactly
  what was left; no other resources are touched.
- If a run is interrupted before a room/bookmark cleanup, the room title
  `xmpp-live-<run>` identifies the run's own room; remove only that room
  through the app or admin tooling, never unrelated rooms.
- If PQ initialisation reports a missing `libomemo_pq_frb.so`, set
  `OMEMO_PQ_LIBRARY` to the host release library (see Prerequisites).
- If the Linux test app fails to start, run under a display or `xvfb-run`
  (the runner does this when `DISPLAY` is empty).
- `dart test integration_test/xmpp_live/local/xmpp_live_logic_test.dart`
  exercises the opt-in and evidence rules without building the app or opening
  a socket.

## Why this is an honest acceptance

- A failed encrypted send or decrypt is a `FAIL`, never a silent plaintext
  retry: the two-party test asserts `OM`/`PQ` labels, no `error:*` rows, no
  inbound decryption failures, and that the requested track is what was stored.
- A missing capability is a `SKIP` with the concrete reason, not a pass.
- "Exactly once" is measured from the real per-account database rows and
  re-checked after an observation window; inbound archive flags are recorded
  separately so archive recovery is claimed only when actually observed.
- Account MAM query success, cursor movement, or capability discovery is never
  reported as decryption: archive claims require a catch-up event whose opened
  body matches the marker on the expected track, and the archive-only
  installation additionally requires the stored row with no live event.
- The group scenario uses ten independent accounts and a freshly created room;
  direct/PM checks use the app's real recipient resolution and routing.
