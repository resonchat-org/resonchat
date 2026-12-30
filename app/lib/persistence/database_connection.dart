// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Platform-swapped Drift executor (matrix-dart-sdk style conditional import):
//   native → SQLCipher / SQLite file
//   web    → SQLite3MultipleCiphers Wasm + OPFS / IndexedDB

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/database_connection_io.dart'
    if (dart.library.js_interop) 'package:resonchat/persistence/database_connection_web.dart';

Future<QueryExecutor> openPrefsDatabaseConnection() =>
    openEncryptedStore(prefsDatabaseName);

Future<QueryExecutor> openAccountDatabaseConnection(String accountId) {
  if (accountId.isEmpty) {
    throw ArgumentError('Invalid account database identifier');
  }
  return openEncryptedStore('$accountDatabasePrefix$accountId');
}

/// Drift normally sets user_version after the migration callback returns.
/// Commit it with the DDL so interruption cannot replay a completed upgrade.
Future<void> installSchema(
  GeneratedDatabase db,
  Future<void> Function() create,
) => db.transaction(() async {
  await create();
  await db.customStatement('PRAGMA user_version = ${db.schemaVersion}');
});
