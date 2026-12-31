// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import 'package:resonchat/persistence/account/account_database.dart';

class CacheDao extends DatabaseAccessor<AccountDatabase> {
  CacheDao(super.db);

  Future<({String revision, Uint8List bytes})?> cachedAvatar(String key) async {
    final row = await customSelect(
      'SELECT revision, bytes FROM avatar_cache WHERE key=?',
      variables: [Variable.withString(key)],
    ).getSingleOrNull();
    if (row == null) return null;
    return (
      revision: row.read<String>('revision'),
      bytes: row.read<Uint8List>('bytes'),
    );
  }

  Future<void> forgetAvatar(String key) =>
      customStatement('DELETE FROM avatar_cache WHERE key=?', [key]);

  Future<void> storeThumbnail(
    String key,
    String revision,
    Uint8List bytes,
  ) async {
    await customStatement(
      'INSERT OR REPLACE INTO avatar_cache(key,revision,bytes) VALUES (?,?,?)',
      [key, revision, bytes],
    );
    attachedDatabase.onCacheWrite?.call();
  }

  Future<void> cacheContactNotes(Map<String, String> notes) async {
    try {
      await attachedDatabase.metadataDao.setMetaValue(
        'xmpp_annotations',
        jsonEncode(notes),
      );
      attachedDatabase.onCacheWrite?.call();
    } catch (error, stack) {
      Logger('ContactNoteCache').warning('Snapshot write failed', error, stack);
    }
  }

  Future<String?> cachedContactNote(String peer) async {
    final raw = await attachedDatabase.metadataDao.metaValue(
      'xmpp_annotations',
    );
    if (raw == null) return null;
    try {
      final notes = jsonDecode(raw);
      if (notes is! Map<String, dynamic>) return null;
      final note = notes[peer.toLowerCase()];
      return note is String ? note : '';
    } on FormatException {
      return null;
    }
  }
}
