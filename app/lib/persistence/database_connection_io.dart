// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/sqlite_guard.dart';
import 'package:resonchat/security/vault.dart';

/// Shared preferences DB (`resonchat.sqlite3`). Not an account store.
Future<QueryExecutor> openPrefsDatabaseConnection() =>
    _openFile('$prefsDatabaseName.sqlite3');

/// Per-account DB (`resonchat_<accountId>.sqlite3`). [accountId] is required.
Future<QueryExecutor> openAccountDatabaseConnection(String accountId) {
  final id = accountId.trim();
  if (id.isEmpty) {
    throw ArgumentError.value(accountId, 'accountId', 'must be non-empty');
  }
  return _openFile('$accountDatabasePrefix$id.sqlite3');
}

/// Unlocks [db] with [passphrase] and proves that it worked.
///
/// Proving it is the whole point. `PRAGMA key` is silently ignored by a plain
/// SQLite build (unknown pragmas are not errors), and an *incorrect* key is
/// only detected on the first read — so a probe that merely issues the pragma
/// happily reports success on a connection that is not encrypted. Both checks
/// below turn a silent downgrade into a loud failure:
///
///  * `cipher_version` is empty unless SQLCipher is actually linked in;
///  * the `sqlite_master` read forces the key to be used, and throws if the
///    file does not open with it.
///
/// Exposed rather than private so `test/persistence/` can pin both behaviours.
void applyCipherKey(Database db, List<int> passphrase) {
  try {
    db.execute("PRAGMA key = \"x'${_hex(passphrase)}'\";");
  } catch (_) {
    // A SQLite exception may include the entire SQL statement.
    throw StateError('Cannot apply database key');
  }
  db.execute('PRAGMA cipher_memory_security = ON');

  final cipher = db.select('PRAGMA cipher_version;');
  if (cipher.isEmpty || cipher.first.values.first == null) {
    throw StateError(
      'SQLCipher is not available in this build (cipher_version is empty), '
      'so the database cannot be encrypted. Refusing to open it unencrypted.',
    );
  }

  db.select('SELECT count(*) FROM sqlite_master;');
}

/// Opens a Drift [QueryExecutor] for one SQLite file on IO platforms.
Future<QueryExecutor> _openFile(String name) async {
  // Same private directory as the developer log (`~/.local/share/<id>` on
  // Linux). Documents is the user's own files, not the account store.
  final dir = await getApplicationSupportDirectory();
  final file = File(p.join(dir.path, name));

  final secret = await Vault.instance.derive('database/$name');
  final passphrase = Uint8List.fromList(await secret.extractBytes());
  secret.destroy();
  try {
    // Probe before handing the file to Drift, so a failure is reported here,
    // with a message about the key, instead of surfacing later as a query error.
    final probe = sqlite3.open(file.path);
    try {
      applyCipherKey(probe, passphrase);
    } finally {
      probe.close();
    }

    // `sqlite3:` goes through `guardedSqlite3` so Drift's unconditional
    // `useNativeFunctions()` is skipped — registering a Dart SQL function needs
    // executable memory, which Android denies to apps (SIGABRT at startup).
    // See `sqlite_guard.dart`.
    return NativeDatabase.createInBackground(
      file,
      sqlite3: guardedSqlite3,
      setup: (db) {
        try {
          applyCipherKey(db, passphrase);
        } finally {
          passphrase.fillRange(0, passphrase.length, 0);
        }
      },
    );
  } catch (_) {
    passphrase.fillRange(0, passphrase.length, 0);
    rethrow;
  }
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
