// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/session.dart';

/// Use the account list without clearing the Drift cache or leaving DMs.
class MatrixBlocks {
  MatrixBlocks(this.session);
  final MatrixSession session;
  static const type = 'm.ignored_user_list';
  Set<String>? _pending;
  bool _writing = false;

  Iterable<String> get users => _pending ?? session.client.ignoredUsers;
  bool contains(String? id) {
    if (id == null) return false;
    final ignored = session.client.accountData[type]?.content['ignored_users'];
    return _pending?.contains(id) ??
        (ignored is Map && ignored.containsKey(id));
  }

  void synced() {
    _pending = null;
    session.refreshBlocks();
  }

  Future<void> set(String id, bool blocked) async {
    final client = session.client;
    final me = client.userID;
    if (me == null || me == id || mx.UserId.tryParse(id) == null || _writing) {
      throw StateError('Invalid block update');
    }
    _writing = true;
    try {
      Map<String, Object?> current;
      try {
        current = await client.getAccountData(me, type);
      } on mx.MatrixException catch (e) {
        if (e.errcode != 'M_NOT_FOUND') rethrow;
        current = {};
      }
      final entries = Map<String, Object?>.from(
        (current['ignored_users'] as Map?) ?? {},
      );
      if (blocked) {
        entries[id] = {};
      } else {
        entries.remove(id);
      }
      await client.setAccountData(me, type, {
        ...current,
        'ignored_users': entries,
      });
      _pending = entries.keys.toSet();
      session.refreshBlocks();
    } finally {
      _writing = false;
    }
  }
}
