// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/encryption/track.dart';

enum KeyIssue { temporary, missing, restricted, security }

typedef KeyTarget = ({String jid, int? device});
typedef KeyIssues = Map<KeyTarget, KeyIssue>;

KeyIssue pubSubIssue(PubSubError error) => switch (error) {
  ItemNotFoundError() ||
  NodeNotFoundError() ||
  NoItemReturnedError() => KeyIssue.missing,
  ForbiddenError() ||
  NotAuthorizedError() ||
  NotAllowedError() ||
  NotSubscribedError() ||
  RegistrationRequiredError() => KeyIssue.restricted,
  MalformedResponseError() => KeyIssue.security,
  _ => KeyIssue.temporary,
};

/// Per-stream negative cache. A failed read never replaces stored identities.
class KeyFailures {
  KeyFailures({DateTime Function()? now}) : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  final _entries = <(Track, KeyTarget), ({KeyIssue issue, DateTime until})>{};
  final _generation = <String, int>{};
  int _epoch = 0;
  (int, int) generation(String owner) => (_epoch, _generation[owner] ?? 0);

  static final _log = Logger('KeyFetch');

  KeyIssue? get(Track track, String jid, [int? device]) {
    final id = (track, (jid: jid, device: device));
    final entry = _entries[id];
    if (entry == null) return null;
    if (_now().isBefore(entry.until)) return entry.issue;
    _entries.remove(id);
    return null;
  }

  void record(
    Track track,
    String jid,
    int? device,
    KeyIssue issue,
    Object reason, {
    (int, int)? started,
  }) {
    if (started != null && generation(jid) != started) return;
    final delay = switch (issue) {
      KeyIssue.temporary => const Duration(seconds: 15),
      KeyIssue.missing when device == null => const Duration(hours: 24),
      _ => const Duration(hours: 1),
    };
    final stage = device == null ? 'list' : 'bundle';
    _log.info('${track.name} $stage result=$reason retry=${delay.inSeconds}s');
    _entries[(track, (jid: jid, device: device))] = (
      issue: issue,
      until: _now().add(delay),
    );
  }

  // Roster and device notifications must see the same lifetime as a lookup.
  void _expire() {
    final now = _now();
    _entries.removeWhere((_, entry) => !now.isBefore(entry.until));
  }

  KeyIssues forOwners(Track track, Set<String> owners) {
    _expire();
    return {
      for (final entry in _entries.entries)
        if (entry.key.$1 == track && owners.contains(entry.key.$2.jid))
          entry.key.$2: entry.value.issue,
    };
  }

  bool restricted(String jid) {
    _expire();
    return _entries.entries.any(
      (e) => e.key.$2.jid == jid && e.value.issue == KeyIssue.restricted,
    );
  }

  void clear(String jid, {Track? track}) {
    _generation[jid] = (_generation[jid] ?? 0) + 1;
    _entries.removeWhere(
      (key, _) => key.$2.jid == jid && (track == null || key.$1 == track),
    );
  }

  /// A foreground send may retry a transient failure immediately. Confirmed
  /// missing, restricted and security outcomes keep their negative cache.
  void clearTemporary(String jid, {Track? track}) {
    _entries.removeWhere(
      (key, entry) =>
          key.$2.jid == jid &&
          entry.issue == KeyIssue.temporary &&
          (track == null || key.$1 == track),
    );
  }

  void clearAll() {
    _epoch++;
    _generation.clear();
    _entries.clear();
  }
}

/// Remember a decision only for this owner, device, reason and device list.
Set<String> issueTokens(KeyIssues issues, Map<String, Set<int>> devices) => {
  for (final e in issues.entries)
    jsonEncode([
      e.key.jid,
      e.key.device,
      e.value.name,
      (devices[e.key.jid] ?? <int>{}).toList()..sort(),
    ]),
};
