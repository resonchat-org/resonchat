// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

typedef ReviewTrustFn = Future<bool> Function(SendReview review);

/// Only the roster and track shown to the sender may be approved.
class SendReview {
  const SendReview({
    required this.track,
    required this.members,
    required this.group,
    this.added = const {},
    this.keyless = const {},
    this.excluded = const {},
  });

  final Track track;
  final List<String> members;
  final bool group;
  final Set<String> added;
  final Set<String> keyless;
  final Set<String> excluded;
}

/// A missing list or bundle must never count as an empty device list.
class SendKeysUnavailable implements Exception {
  const SendKeysUnavailable();
}

class GroupConsent {
  GroupConsent(this.db, String room, Track track)
    : _suffix = track == Track.pqOmemo
          ? room.toLowerCase()
          : 'classic:${room.toLowerCase()}';
  final AppDatabase db;
  final String _suffix;

  Future<Set<String>> _read(String name) async {
    final raw = await db.metaValue('$name:$_suffix');
    if (raw == null || raw.isEmpty) return {};
    try {
      return (jsonDecode(raw) as List)
          .cast<String>()
          .map((s) => s.toLowerCase())
          .toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(String name, Set<String> value) =>
      db.setMetaValue('$name:$_suffix', jsonEncode(value.toList()..sort()));

  Future<Set<String>> excluded() => _read('keyless_excluded');

  Future<void> saveExcluded(Set<String> value) => db.transaction(() async {
    await _write('keyless_excluded', value);
    await _write('keyless_accepted', value);
  });

  Future<void> approve(Iterable<String> members) =>
      _write('encryption_members', members.toSet());

  /// Forget leavers and expire consent even when the returning key still
  /// needs a trust decision.
  Future<({Set<String> added, Set<String> excluded})> reconcile(
    Set<String> members,
    Set<String> keyless,
  ) => db.transaction(() async {
    final previous = await _read('encryption_members');
    final skipped = await excluded();
    final accepted = await _read('keyless_accepted');
    if (previous.removeWhereChanged((jid) => !members.contains(jid))) {
      await approve(previous);
    }
    if (skipped.removeWhereChanged((jid) => !keyless.contains(jid))) {
      await _write('keyless_excluded', skipped);
    }
    if (accepted.removeWhereChanged((jid) => !keyless.contains(jid))) {
      await _write('keyless_accepted', accepted);
    }
    return (added: members.difference(previous), excluded: skipped);
  });
}

extension on Set<String> {
  bool removeWhereChanged(bool Function(String) remove) {
    final count = length;
    removeWhere(remove);
    return length != count;
  }
}
