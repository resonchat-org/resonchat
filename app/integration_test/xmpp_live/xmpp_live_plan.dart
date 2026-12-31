// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Pure planning, opt-in gating and evidence rules for the live XMPP suite.
//
// This file deliberately imports only the Dart SDK: the same rules can be
// exercised without Flutter, credentials or a network. The live harness turns
// real database rows and inbound events into the evidence records below.

import 'dart:math';

/// Environment variable that must be exactly `1` before a live suite may run.
const String liveOptInEnv = 'RESONCHAT_XMPP_LIVE';

/// Test server JID domain (the local isolated Prosody uses `resonchat.test`).
const String liveDomainEnv = 'RESONCHAT_XMPP_LIVE_DOMAIN';

/// Shared password for the dedicated test accounts. Never printed or stored.
const String livePasswordEnv = 'RESONCHAT_XMPP_TEST_PASSWORD';

const String liveTwoAccountsEnv = 'RESONCHAT_XMPP_LIVE_TWO_ACCOUNTS';
const String liveGroupAccountsEnv = 'RESONCHAT_XMPP_LIVE_GROUP_ACCOUNTS';

/// Directory for disposable test databases and the mock keystore state.
const String liveStateEnv = 'RESONCHAT_XMPP_LIVE_STATE';

/// Seconds allowed for each bounded wait (default 90, clamped to 10..300).
const String liveTimeoutEnv = 'RESONCHAT_XMPP_LIVE_TIMEOUT';

/// Seconds to re-observe after an expected state, catching late duplicates
/// or leaks into a conversation that must stay untouched (default 10).
const String liveObservationEnv = 'RESONCHAT_XMPP_LIVE_OBSERVE';

/// Stable, non-secret label for one run. Markers and the room title use it.
const String liveRunIdEnv = 'RESONCHAT_XMPP_LIVE_RUN';

/// Second opt-in required for any domain outside reserved/loopback test names.
const String liveAllowRemoteEnv = 'RESONCHAT_XMPP_LIVE_ALLOW_REMOTE';

const int defaultLiveTimeoutSeconds = 90;
const int defaultLiveObservationSeconds = 10;

/// The skip line shown when no explicit opt-in was given.
const String liveSkipReason =
    'live XMPP scenario skipped: explicit opt-in required. Set '
    '$liveOptInEnv=1 and the test-server/account variables documented in '
    'integration_test/xmpp_live/README.md. No credentials or network are used '
    'without it.';

/// How many independent accounts each scenario needs.
const int twoPartyAccountCount = 2;
const int groupAccountCount = 10;

final RegExp _localPartPattern = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');
final RegExp _domainPattern = RegExp(r'^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$');

/// Parsed, validated environment for a live run.
///
/// `password` is intentionally never part of [toString]; callers must not
/// print the object's raw environment either.
class LiveRunConfig {
  const LiveRunConfig._({
    required this.optedIn,
    required this.ready,
    required this.skipReason,
    required this.problem,
    required this.domain,
    required this.password,
    required this.twoPartyAccounts,
    required this.groupAccounts,
    required this.stateDir,
    required this.timeout,
    required this.observation,
    required this.runId,
  });

  /// Builds and validates the configuration without touching the network.
  factory LiveRunConfig.fromEnvironment(
    Map<String, String> env, {
    String? generatedRunId,
  }) {
    final optedIn = env[liveOptInEnv] == '1';
    if (!optedIn) {
      return const LiveRunConfig._(
        optedIn: false,
        ready: false,
        skipReason: liveSkipReason,
        problem: null,
        domain: '',
        password: null,
        twoPartyAccounts: [],
        groupAccounts: [],
        stateDir: '',
        timeout: Duration(seconds: defaultLiveTimeoutSeconds),
        observation: Duration(seconds: defaultLiveObservationSeconds),
        runId: '',
      );
    }

    final problems = <String>[];
    final rawDomain = (env[liveDomainEnv] ?? '').trim().toLowerCase();
    final domain = rawDomain;
    if (domain.isEmpty) {
      problems.add('$liveDomainEnv is required');
    } else if (!_domainPattern.hasMatch(domain) ||
        domain.contains('..') ||
        domain.length > 253) {
      problems.add('$liveDomainEnv is not a bare JID domain');
    } else if (!_isLocalOrReservedTestDomain(domain) &&
        env[liveAllowRemoteEnv] != '1') {
      problems.add(
        '$liveDomainEnv=$domain is not a loopback/reserved test domain; '
        'authorized remote test servers also need $liveAllowRemoteEnv=1',
      );
    }

    final password = env[livePasswordEnv] ?? '';
    if (password.isEmpty) {
      problems.add('$livePasswordEnv is required (value is never logged)');
    }

    final two = _parseAccounts(
      env[liveTwoAccountsEnv],
      envName: liveTwoAccountsEnv,
      expected: twoPartyAccountCount,
      problems: problems,
    );
    final group = _parseAccounts(
      env[liveGroupAccountsEnv],
      envName: liveGroupAccountsEnv,
      expected: groupAccountCount,
      problems: problems,
    );

    final stateDir = (env[liveStateEnv] ?? '').trim();
    if (stateDir.isEmpty) {
      problems.add('$liveStateEnv is required for disposable client state');
    }

    final timeoutSeconds = _positiveInt(
      env[liveTimeoutEnv],
      fallback: defaultLiveTimeoutSeconds,
      min: 10,
      max: 300,
      problems: problems,
      name: liveTimeoutEnv,
    );
    final observationSeconds = _positiveInt(
      env[liveObservationEnv],
      fallback: defaultLiveObservationSeconds,
      min: 1,
      max: 60,
      problems: problems,
      name: liveObservationEnv,
    );

    final rawRunId = (env[liveRunIdEnv] ?? '').trim();
    final runId = _sanitizeRunId(
      rawRunId.isEmpty ? _generatedRunId(generatedRunId) : rawRunId,
    );

    return LiveRunConfig._(
      optedIn: true,
      ready: problems.isEmpty,
      skipReason: null,
      problem: problems.isEmpty ? null : problems.join('; '),
      domain: domain,
      password: password.isEmpty ? null : password,
      twoPartyAccounts: List.unmodifiable(two),
      groupAccounts: List.unmodifiable(group),
      stateDir: stateDir,
      timeout: Duration(seconds: timeoutSeconds),
      observation: Duration(seconds: observationSeconds),
      runId: runId,
    );
  }

  final bool optedIn;
  final bool ready;

  /// Set only when the scenario must be reported as skipped.
  final String? skipReason;

  /// Set when the caller opted in but the environment is incomplete/unsafe.
  final String? problem;

  final String domain;
  final String? password;
  final List<String> twoPartyAccounts;
  final List<String> groupAccounts;
  final String stateDir;
  final Duration timeout;
  final Duration observation;
  final String runId;

  String jidFor(String account) => '$account@$domain';

  String get twoPartyAccountList => twoPartyAccounts.join(',');
  String get groupAccountList => groupAccounts.join(',');

  @override
  String toString() =>
      'LiveRunConfig(optedIn: $optedIn, ready: $ready, domain: $domain, '
      'twoPartyAccounts: $twoPartyAccountList, '
      'groupAccounts: $groupAccountList, stateDir: $stateDir, '
      'timeout: ${timeout.inSeconds}s, observation: ${observation.inSeconds}s, '
      'runId: $runId, password: ${password == null ? 'unset' : '<redacted>'})';
}

bool _isLocalOrReservedTestDomain(String domain) =>
    domain == 'resonchat.test' ||
    domain == 'localhost' ||
    domain.endsWith('.test') ||
    domain.endsWith('.localhost');

List<String> _parseAccounts(
  String? raw, {
  required String envName,
  required int expected,
  required List<String> problems,
}) {
  final parts = (raw ?? '')
      .split(',')
      .map((value) => value.trim().toLowerCase())
      .where((value) => value.isNotEmpty)
      .toList();
  if (parts.isEmpty) {
    problems.add('$envName is required');
    return const [];
  }
  final seen = <String>{};
  final valid = <String>[];
  for (final account in parts) {
    if (!_localPartPattern.hasMatch(account) || account.contains('@')) {
      problems.add('$envName contains an invalid bare account name');
      continue;
    }
    if (account == 'admin') {
      problems.add('$envName must not use the server admin account');
      continue;
    }
    if (!seen.add(account)) {
      problems.add('$envName contains duplicate accounts');
      continue;
    }
    valid.add(account);
  }
  if (parts.length != expected) {
    problems.add('$envName must name exactly $expected distinct accounts');
  }
  return valid;
}

int _positiveInt(
  String? raw, {
  required int fallback,
  required int min,
  required int max,
  required List<String> problems,
  required String name,
}) {
  if (raw == null || raw.trim().isEmpty) return fallback;
  final value = int.tryParse(raw.trim());
  if (value == null || value < min || value > max) {
    problems.add('$name must be an integer between $min and $max');
    return fallback;
  }
  return value;
}

String _generatedRunId(String? supplied) {
  if (supplied != null && supplied.trim().isNotEmpty) {
    return _sanitizeRunId(supplied);
  }
  final now = DateTime.now().toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  final stamp =
      '${now.year}${two(now.month)}${two(now.day)}T'
      '${two(now.hour)}${two(now.minute)}${two(now.second)}Z';
  final suffix = Random().nextInt(1 << 16).toRadixString(16).padLeft(4, '0');
  return '$stamp-$suffix';
}

String _sanitizeRunId(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final safe = cleaned.isEmpty ? 'run' : cleaned;
  return safe.length <= 32 ? safe : safe.substring(0, 32);
}

/// Unique, ASCII-only body used to follow one message through live delivery,
/// archive catch-up and redelivery.
String liveMarker({
  required String runId,
  required String kind,
  int index = 1,
}) {
  final safeKind = kind
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final safeRun = _sanitizeRunId(runId);
  return 'xmpp-live:$safeRun:${safeKind.isEmpty ? 'msg' : safeKind}:$index';
}

/// Title for the dedicated room created by one run.
String liveRoomTitle(String runId) => 'xmpp-live-${_sanitizeRunId(runId)}';

/// Protection label shown by the wire `enc_mode` column.
String classifyEncMode(String wire) {
  if (wire == 'error' || wire.startsWith('error:')) return 'error';
  final base = wire.split(':').first;
  return switch (base) {
    'NO' => 'NO',
    'OM' => 'OM',
    'PQ' => 'PQ',
    _ => 'unknown',
  };
}

/// Whether a stored wire token records a successfully opened message on
/// [expectedLabel] (`NO`, `OM` or `PQ`). `error:*` never matches.
bool trackMatches(String wire, String expectedLabel) =>
    classifyEncMode(wire) == expectedLabel;

/// One stored message row, copied out of the real database for verification.
class LiveRow {
  const LiveRow({
    required this.account,
    required this.chat,
    required this.body,
    required this.sender,
    required this.encMode,
    required this.incoming,
    this.stanzaId = '',
    this.mucRoute = '',
    this.roomStanzaId = '',
    this.privateNick = '',
    this.replyTo = '',
  });

  final String account;
  final String chat;
  final String body;
  final String sender;
  final String encMode;
  final bool incoming;
  final String stanzaId;
  final String mucRoute;
  final String roomStanzaId;
  final String privateNick;
  final String replyTo;

  String get track => classifyEncMode(encMode);
  bool get decryptionFailed => classifyEncMode(encMode) == 'error';
}

/// One inbound event observed on the app's real inbound pipeline.
class LiveInbound {
  const LiveInbound({
    required this.account,
    required this.from,
    required this.body,
    required this.type,
    required this.fromArchive,
    required this.catchUp,
    required this.archivePurpose,
    required this.track,
    required this.decryptionFailed,
    required this.carbon,
    this.stanzaId = '',
    this.originId = '',
    this.roomStanzaId = '',
  });

  final String account;
  final String from;
  final String body;
  final String? type;
  final bool fromArchive;
  final bool catchUp;
  final String? archivePurpose;

  /// Stored label (`NO`, `OM`, `PQ`), or empty when the wire declared nothing
  /// this client implements.
  final String track;
  final bool decryptionFailed;
  final bool carbon;
  final String stanzaId;
  final String originId;
  final String roomStanzaId;
}

/// Rows whose stored body is exactly [marker].
List<LiveRow> liveRowsForMarker(Iterable<LiveRow> rows, String marker) =>
    rows.where((row) => row.body == marker).toList(growable: false);

/// Number of stored rows whose body is exactly [marker].
int liveRowCount(Iterable<LiveRow> rows, String marker) =>
    liveRowsForMarker(rows, marker).length;

/// Rows grouped by the test account that owns each database.
List<LiveRow> liveRowsOf(List<LiveRow> rows, String account) =>
    rows.where((row) => row.account == account).toList(growable: false);

Map<String, int> liveMarkerCountsByAccount(
  Map<String, List<LiveRow>> rowsByAccount,
  String marker,
) => {
  for (final entry in rowsByAccount.entries)
    entry.key: liveRowCount(entry.value, marker),
};

/// Accounts that hold a row for [marker] although they are not allowed to.
List<String> liveIsolationViolations(
  Map<String, List<LiveRow>> rowsByAccount,
  String marker,
  Set<String> allowedAccounts,
) => [
  for (final entry in rowsByAccount.entries)
    if (!allowedAccounts.contains(entry.key) &&
        liveRowCount(entry.value, marker) != 0)
      entry.key,
];

/// Checks every marker appears exactly once in [rows].
List<String> liveSingleCopyViolations(
  Iterable<LiveRow> rows,
  Iterable<String> markers,
) => [
  for (final marker in markers)
    if (liveRowCount(rows, marker) != 1)
      '$marker=${liveRowCount(rows, marker)}',
];

/// Every stored row for each expected marker must carry its expected track.
List<String> liveTrackViolations(
  Iterable<LiveRow> rows,
  Map<String, String> expectedTrackByMarker,
) {
  final out = <String>[];
  for (final entry in expectedTrackByMarker.entries) {
    final matches = liveRowsForMarker(rows, entry.key);
    if (matches.isEmpty) {
      out.add('${entry.key}:missing');
      continue;
    }
    for (final row in matches) {
      if (!trackMatches(row.encMode, entry.value)) {
        out.add('${row.account}:${row.encMode}');
      }
    }
  }
  return out;
}

/// Inbound events whose body is exactly [marker].
List<LiveInbound> liveInboundForMarker(
  Iterable<LiveInbound> events,
  String marker,
) => events.where((event) => event.body == marker).toList(growable: false);

/// True when [marker] was actually recovered from the account/room archive.
bool liveSawCatchUp(Iterable<LiveInbound> events, String marker) =>
    liveInboundForMarker(
      events,
      marker,
    ).any((event) => event.fromArchive && event.catchUp);

/// True when [marker] was delivered as a fresh, non-archive event.
bool liveSawLiveDelivery(Iterable<LiveInbound> events, String marker) =>
    liveInboundForMarker(events, marker).any((event) => !event.fromArchive);

/// True when at least one inbound event for [marker] was opened on the
/// expected track and none reported a decryption failure.
bool liveOpenedAs(
  Iterable<LiveInbound> events,
  String marker,
  String expectedTrack,
) {
  final matches = liveInboundForMarker(events, marker);
  return matches.isNotEmpty &&
      matches.every((event) => !event.decryptionFailed) &&
      matches.any((event) => event.track == expectedTrack);
}

/// True when [marker] was decrypted from a fresh, non-archive delivery.
bool liveSawDecryptedLive(
  Iterable<LiveInbound> events,
  String marker,
  String expectedTrack,
) => liveInboundForMarker(events, marker).any(
  (event) =>
      !event.fromArchive &&
      !event.decryptionFailed &&
      event.track == expectedTrack,
);

/// True when [marker] was decrypted from an archive catch-up event.
///
/// A successful MAM query or an archive event with an empty/failed body does
/// not count: only an opened payload of the right track on a catch-up event.
bool liveSawDecryptedCatchUp(
  Iterable<LiveInbound> events,
  String marker,
  String expectedTrack,
) => liveInboundForMarker(events, marker).any(
  (event) =>
      event.fromArchive &&
      event.catchUp &&
      !event.decryptionFailed &&
      event.track == expectedTrack,
);

/// Path that first opened [marker] on [expectedTrack]: `live`, `archive`, or
/// `none`. Later duplicates do not change the source of the stored row.
String liveFirstDecryptedPath(
  Iterable<LiveInbound> events,
  String marker,
  String expectedTrack,
) {
  for (final event in events) {
    if (event.body == marker &&
        !event.decryptionFailed &&
        event.track == expectedTrack) {
      return event.fromArchive ? 'archive' : 'live';
    }
  }
  return 'none';
}

/// Sanitized shape of archive catch-up events: counts, tracks, failure state
/// and bare senders. Deliberately never includes bodies, credentials or raw
/// stanzas, so a failed archive replay can be reported without dumping logs.
String liveArchiveShape(Iterable<LiveInbound> events) {
  final archive = events.where((event) => event.fromArchive).toList();
  if (archive.isEmpty) return 'archive events=0';
  final failed = archive.where((event) => event.decryptionFailed).length;
  final withBody = archive.where((event) => event.body.isNotEmpty).length;
  final catchUp = archive.where((event) => event.catchUp).length;
  final tracks = {
    for (final event in archive) event.track.isEmpty ? '?' : event.track,
  }.toList()..sort();
  final sources = {
    for (final event in archive) event.from.split('/').first,
  }.toList()..sort();
  return 'archive events=${archive.length} catchUp=$catchUp '
      'failed=$failed body=$withBody tracks=${tracks.join('/')} '
      'sources=${sources.join(',')}';
}

/// Short, non-sensitive description of one row (never contains credentials).
String describeLiveRow(LiveRow row) =>
    '${row.account} chat=${row.chat} sender=${row.sender} '
    'incoming=${row.incoming} enc=${row.encMode} '
    'route=${row.mucRoute} private=${row.privateNick} '
    'reply=${row.replyTo.isEmpty ? '-' : 'present'} '
    'roomId=${row.roomStanzaId.isEmpty ? '-' : 'present'}';

/// Short, non-sensitive description of one inbound event.
String describeLiveInbound(LiveInbound event) =>
    '${event.account} from=${event.from} type=${event.type} '
    'archive=${event.archivePurpose ?? '-'} catchUp=${event.catchUp} '
    'track=${event.track.isEmpty ? '?' : event.track} '
    'failed=${event.decryptionFailed} carbon=${event.carbon}';
