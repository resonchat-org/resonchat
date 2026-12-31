// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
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
    this.issues = const {},
    this.tokens = const {},
    this.available = const {},
    this.refresh,
    this.pending,
  });

  final KeyIssues issues;
  final Set<String> tokens;
  final Map<String, Set<int>> available;
  final Future<SendReview?> Function(String? only)? refresh;
  final Future<SendReview?>? pending;
  final Track track;
  final List<String> members;
  final bool group;
  final Set<String> added;
  final Set<String> keyless;
}

/// A missing list or bundle must never count as an empty device list.
class SendKeysUnavailable implements Exception {
  const SendKeysUnavailable();
}

class SendConsent {
  SendConsent(this.db, String target, Track track)
    : _suffix = '${track.stored}:${target.toLowerCase()}';
  final AccountDatabase db;
  final String _suffix;

  Future<Set<String>> _read(String name) async {
    final raw = await db.metadataDao.metaValue('$name:$_suffix');
    if (raw == null || raw.isEmpty) return {};
    try {
      return (jsonDecode(raw) as List).cast<String>().toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(String name, Set<String> value) => db.metadataDao
      .setMetaValue('$name:$_suffix', jsonEncode(value.toList()..sort()));

  Future<bool> hasRemindersDisabled() async =>
      (await _read('skipped_devices')).isNotEmpty;
  Future<void> rememberIssues(Set<String> tokens) =>
      _write('skipped_devices', tokens);
  Future<Set<String>> reconcileIssues(Set<String> current) async {
    return db.transaction(() async {
      final stored = await _read('skipped_devices');
      final remaining = stored.intersection(current);
      if (remaining.length != stored.length) await rememberIssues(remaining);
      return remaining;
    });
  }

  Future<void> approve(Iterable<String> members) =>
      _write('encryption_members', members.toSet());

  Future<Set<String>> addedMembers(Set<String> members) async {
    final previous = await _read('encryption_members');
    if (!members.containsAll(previous)) {
      await approve(previous.intersection(members));
    }
    return members.difference(previous);
  }
}
