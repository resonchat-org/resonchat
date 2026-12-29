// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:resonchat/security/vault.dart';

/// This separate SQLite file contains only authenticated ciphertext and
/// public parameters. A single transaction switches the whole envelope.
class NativeEnvelopeStore implements EnvelopeStore {
  NativeEnvelopeStore({this.directory = getApplicationSupportDirectory});
  final Future<Directory> Function() directory;

  Future<T> _withDatabase<T>(T Function(Database, Directory) run) async {
    final root = await directory();
    final db = sqlite3.open(p.join(root.path, 'resonchat.keys'));
    try {
      db.execute('PRAGMA synchronous=FULL');
      db.execute('PRAGMA secure_delete=ON');
      db.execute(
        'CREATE TABLE IF NOT EXISTS envelope (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL)',
      );
      return run(db, root);
    } finally {
      db.close();
    }
  }

  String? _read(Database db, Directory root) {
    final rows = db.select('SELECT value FROM envelope WHERE id=1');
    if (rows.isNotEmpty) return rows.single['value'] as String;
    if (root.listSync(followLinks: false).any((file) {
      final name = p.basename(file.path);
      return name.startsWith('resonchat') && name.endsWith('.sqlite3') ||
          file is Directory &&
              (name == 'media' || name == 'backgrounds') &&
              file.listSync().isNotEmpty;
    })) {
      throw StateError('Missing key envelope for existing data');
    }
    return null;
  }

  @override
  Future<String?> read() => _withDatabase(_read);

  @override
  Future<void> replace(String? expected, String value) => _withDatabase((
    db,
    root,
  ) {
    db.execute('BEGIN IMMEDIATE');
    try {
      if (_read(db, root) != expected) throw StateError('Key envelope changed');
      db.execute('INSERT OR REPLACE INTO envelope VALUES(1,?)', [value]);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  });
}

void installVault() => Vault.instance = Vault(NativeEnvelopeStore());
