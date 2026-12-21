// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/database.dart';

/// All box operations inherit Drift's transaction zone, including nested sync
/// writes. No in-memory write cache can escape a rolled-back transaction.
class DriftMatrixStore implements mx.MatrixStore {
  DriftMatrixStore(this.db);
  final AppDatabase db;
  @override
  mx.Box<T> openBox<T>(String name) => _Box<T>(db, name);
  @override
  Future<void> transaction(Future<void> Function() action) =>
      db.transaction(action);
  @override
  Future<void> clear() => transaction(() async {
    await db.customStatement('DELETE FROM matrix_state');
    await db.customStatement('DELETE FROM matrix_events');
    await db.customStatement('DELETE FROM avatar_cache');
  });
}

class _Box<T> implements mx.Box<T> {
  _Box(this.db, this.name);
  final AppDatabase db;
  final String name;
  String get table => name == 'box_events' ? 'matrix_events' : 'matrix_state';

  Selectable<QueryRow> _rows(String columns, [List<String>? keys]) {
    final filter = keys == null
        ? ''
        : ' AND key IN (${List.filled(keys.length, '?').join(',')})';
    return db.customSelect(
      'SELECT $columns FROM $table WHERE bucket=?$filter',
      variables: [
        Variable(name),
        for (final key in keys ?? const <String>[]) Variable(key),
      ],
    );
  }

  T _decode(QueryRow row) => jsonDecode(row.read<String>('value')) as T;
  @override
  Future<List<String>> getAllKeys() =>
      _rows('key').map((r) => r.read<String>('key')).get();
  Future<Map<String, T>> _values([List<String>? keys]) async => {
    for (final row in await _rows('key,value', keys).get())
      row.read<String>('key'): _decode(row),
  };
  @override
  Future<Map<String, T>> getAllValues() => _values();
  @override
  Future<T?> get(String key) =>
      _rows('value', [key]).map(_decode).getSingleOrNull();
  @override
  Future<List<T?>> getAll(List<String> keys) async {
    final result = <T?>[];
    for (var start = 0; start < keys.length; start += 500) {
      final chunk = keys.skip(start).take(500).toList();
      final values = await _values(chunk);
      result.addAll(chunk.map((key) => values[key]));
    }
    return result;
  }

  @override
  Future<void> put(String key, T value) async {
    await db.customStatement(
      'INSERT OR REPLACE INTO $table (bucket,key,value) VALUES (?,?,?)',
      [name, key, jsonEncode(value)],
    );
    if (matrixCacheBoxes.contains(name)) {
      db.onCacheWrite?.call();
    }
  }

  @override
  Future<void> delete(String key) => db.customStatement(
    'DELETE FROM $table WHERE bucket=? AND key=?',
    [name, key],
  );
  @override
  Future<void> clear() =>
      db.customStatement('DELETE FROM $table WHERE bucket=?', [name]);
}
