// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/account/account_database.dart';

class MetadataDao extends DatabaseAccessor<AccountDatabase> {
  MetadataDao(super.db);

  Future<String?> metaValue(String key) async {
    final row = await (select(
      attachedDatabase.meta,
    )..where((m) => m.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Stream<String?> watchMetaValue(String key) =>
      (select(attachedDatabase.meta)..where((m) => m.key.equals(key)))
          .watchSingleOrNull()
          .map((row) => row?.value)
          .distinct();

  Future<void> setMetaValue(String key, String value) async {
    await into(attachedDatabase.meta).insertOnConflictUpdate(
      MetaCompanion(key: Value(key), value: Value(value)),
    );
  }

  Future<void> deleteMetaValue(String key) async {
    await (delete(attachedDatabase.meta)..where((m) => m.key.equals(key))).go();
  }

  /// Compare literally, including underscores in keys such as room_members:.
  Future<List<MetaData>> metaEntriesWithPrefix(String prefix) {
    return (select(
      attachedDatabase.meta,
    )..where((m) => m.key.substr(1, prefix.runes.length).equals(prefix))).get();
  }
}
