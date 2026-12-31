// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/backends.dart';
import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';
import 'package:sqlite3/wasm.dart';

import 'package:resonchat/persistence/connection/durable_database.dart';

/// A worker owns exactly one database and its filesystem.
Future<({QueryExecutor executor, String backend})> openEncryptedDatabase(
  String name,
  Uint8List key,
  String? backend, {
  bool preferIndexedDb = false,
}) async {
  final sqlite = await WasmSqlite3.loadFromUrlString('sqlite3mc.wasm');
  SimpleOpfsFileSystem? opfs;
  IndexedDbFileSystem? indexed;
  if (backend == 'opfs' || (backend == null && !preferIndexedDb)) {
    try {
      opfs = await SimpleOpfsFileSystem.loadFromStorage('/resonchat-db/$name');
    } catch (_) {
      // Never redirect a previously opened OPFS database to a fresh store.
      if (backend != null) rethrow;
    }
  }
  if (opfs == null) {
    indexed = await IndexedDbFileSystem.open(
      dbName: 'resonchat-db-$name',
      writeAutomatically: false,
    );
  }
  final fs = opfs ?? indexed!;
  CommonDatabase? opened;
  try {
    sqlite.registerVirtualFileSystem(fs, makeDefault: true);
    const path = '/database';
    final exists = fs.xAccess(path, 0) != 0;
    if (backend != null && !exists) throw StateError('Missing database');
    final raw = opened = sqlite.open(
      path,
      vfs: 'multipleciphers-${fs.name}',
      mode: exists ? OpenMode.readWrite : OpenMode.readWriteCreate,
    );
    if (key.length != 32 || raw.select('PRAGMA cipher').isEmpty) {
      throw StateError('Encrypted SQLite unavailable');
    }
    final encoded = key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    raw.execute("PRAGMA key='$encoded'");
    raw.execute('PRAGMA temp_store=MEMORY');
    raw.execute('PRAGMA synchronous=FULL');
    // Keep the rollback journal at a stable path on OPFS. Clearing its
    // header is synced by SQLite instead of relying on directory deletion.
    if (opfs != null) raw.select('PRAGMA journal_mode=PERSIST');
    raw.select('SELECT count(*) FROM sqlite_master');
    if (raw.select('PRAGMA page_count').single.values.single == 0) {
      if (backend != null) throw StateError('Empty database');
      // Write an encrypted header before publishing the backend choice.
      raw.execute('PRAGMA user_version=0');
    }
    await indexed?.flush();
    final delegate = DurableDatabase(
      WasmDatabase.opened(raw).delegate,
      autocommit: () => raw.autocommit,
      flush: indexed?.flush,
      release: () async {
        opfs?.close();
        await indexed?.close();
      },
    );
    return (
      executor: DelegatedDatabase(delegate, isSequential: true),
      backend: opfs == null ? 'idb' : 'opfs',
    );
  } catch (_) {
    opened?.close();
    opfs?.close();
    // Never flush a partially initialized IndexedDB mirror on failure.
    // The caller terminates the worker and drops the in-memory copy.
    throw StateError('Cannot unlock encrypted database');
  } finally {
    key.fillRange(0, key.length, 0);
  }
}
