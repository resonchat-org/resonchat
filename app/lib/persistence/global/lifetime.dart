// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of 'global_database.dart';

final _lifetime = Lock();
GlobalDatabase? _globalSingleton;

GlobalDatabase get globalDatabase {
  final p = _globalSingleton;
  if (p == null) throw StateError('GlobalDatabase not opened');
  return p;
}

Future<void> closeGlobalDatabase() => _lifetime.synchronized(() async {
  final prefs = _globalSingleton;
  if (prefs == null) return;
  _globalSingleton = null;
  await prefs.close();
});

void installGlobalDatabase(GlobalDatabase db) => _globalSingleton = db;

/// Opens (and installs) the global database. Call once from [main].
Future<GlobalDatabase> openGlobalDatabase() => _lifetime.synchronized(() async {
  final existing = _globalSingleton;
  if (existing != null) return existing;
  final db = GlobalDatabase(await openGlobalDatabaseConnection());
  installGlobalDatabase(db);
  return db;
});
