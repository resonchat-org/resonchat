// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/media_store.dart';

/// All box operations inherit Drift's transaction zone, including nested sync
/// writes. No in-memory write cache can escape a rolled-back transaction.
class DriftMatrixStore implements mx.MatrixStore {
  DriftMatrixStore(this.db, {MediaStore? media}) : _media = media ?? mediaStore;
  final MediaStore _media;
  final AccountDatabase db;
  int _historyRevision = 0;
  int get historyRevision => _historyRevision;

  Future<void> keepUpload(String room, String token, Uint8List bytes) =>
      db.customStatement(
        'INSERT OR REPLACE INTO matrix_uploads(room,token,data) VALUES (?,?,?)',
        [room, token, bytes],
      );

  Future<Uint8List?> upload(String token) async =>
      (await db
              .customSelect(
                'SELECT data FROM matrix_uploads WHERE token=?',
                variables: [Variable.withString(token)],
              )
              .getSingleOrNull())
          ?.read<Uint8List>('data');

  Future<void> forgetUpload(String room, [String? token]) => db.customStatement(
    'DELETE FROM matrix_uploads WHERE room=?${token == null ? '' : ' AND token=?'}',
    [room, ?token],
  );

  // Only the SDK's local SENDING fragments can belong to a terminated
  // transport. Leave server events untouched and never recreate queue jobs.
  Future<void> failInterruptedSends() => db.transaction(() async {
    final fragments = await db
        .customSelect(
          "SELECT key,value FROM matrix_state WHERE bucket='box_timeline_fragments' AND key GLOB '*|SENDING'",
        )
        .get();
    final events = openBox<Map>('box_events');
    for (final fragment in fragments) {
      final room = mx.TupleKey.fromString(fragment.read<String>('key'))
          .parts
          .first;
      final tokens = jsonDecode(fragment.read<String>('value')) as List;
      for (final token in tokens.whereType<String>()) {
        final key = mx.TupleKey(room, token).toString();
        final row = await events.get(key);
        final unsigned = row?['unsigned'];
        if (row == null ||
            unsigned is! Map ||
            unsigned['transaction_id'] != token ||
            row['event_id'] != token ||
            row['status'] != mx.EventStatus.sending.intValue) {
          continue;
        }
        row['status'] = mx.EventStatus.error.intValue;
        unsigned[mx.messageSendingStatusKey] = mx.EventStatus.error.intValue;
        await events.put(key, row);
      }
    }
  });

  Future<void> prepareSync() async {
    await failInterruptedSends();
    // Start with initial sync after eviction, even if the previous session
    // wrote another incremental token before shutdown.
    if (await db.metadataDao.metaValue('matrix_members_evicted') != null) {
      await db.transaction(() async {
        await openBox<String>('box_client').delete('prev_batch');
        await db.metadataDao.deleteMetaValue('matrix_members_evicted');
      });
    }
  }

  Stream<List<({String bucket, String key, Object? value})>> exportPages(
    Set<String> boxesToExport, {
    required bool attachments,
  }) async* {
    final placeholders = List.filled(boxesToExport.length, '?').join(',');
    final mediaFilter = attachments ? " OR bucket GLOB 'media:!*'" : '';
    for (final table in ['matrix_state', 'matrix_events']) {
      String? bucket, key;
      while (true) {
        final rows = await db
            .customSelect(
              'SELECT bucket,key,value FROM $table '
              'WHERE (bucket IN ($placeholders)$mediaFilter) '
              "${bucket == null ? '' : 'AND (bucket,key) > (?,?)'} ORDER BY bucket,key LIMIT 128",
              variables: [
                for (final box in boxesToExport) Variable(box),
                if (bucket != null) ...[Variable(bucket), Variable(key!)],
              ],
            )
            .get();
        if (rows.isEmpty) break;
        bucket = rows.last.read<String>('bucket');
        key = rows.last.read<String>('key');
        yield [
          for (final row in rows)
            (
              bucket: row.read<String>('bucket'),
              key: row.read<String>('key'),
              value: jsonDecode(row.read<String>('value')),
            ),
        ];
      }
    }
  }

  Future<String?> attachDownload(
    String room,
    String event,
    String path,
    int revision,
  ) => _media.attachDownload(
    path,
    () => db.transaction(() async {
      if (revision != _historyRevision) return null;
      final box = _mediaPaths(room);
      final existing = await box.get(event);
      if (existing != null && _media.existsSync(existing)) return existing;
      await box.put(event, path);
      return path;
    }),
  );

  @override
  mx.Box<T> openBox<T>(String name) => _Box<T>(db, name);
  @override
  Future<void> transaction(Future<void> Function() action) =>
      db.transaction(action);
  @override
  Future<void> clear() async {
    // Only a full history wipe owns the attachments. Closing a session or
    // clearing the SDK's disposable caches must keep them.
    final paths = await db.transaction(() async {
      final files = await db
          .customSelect(
            "SELECT DISTINCT value FROM matrix_state WHERE bucket GLOB 'media:!*'",
          )
          .map((row) => jsonDecode(row.read<String>('value')) as String)
          .get();
      await db.customStatement('DELETE FROM matrix_state');
      await db.customStatement('DELETE FROM matrix_events');
      await db.customStatement('DELETE FROM matrix_uploads');
      await db.customStatement('DELETE FROM avatar_cache');
      _historyRevision++;
      return files;
    });
    await _media.deletePaths(paths);
  }
}

class _Box<T> implements mx.Box<T> {
  _Box(this.db, this.name);
  final AccountDatabase db;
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

/// Application-owned state kept alongside the SDK's room data.
extension MatrixRoomStorage on DriftMatrixStore {
  mx.Box<int> get _archive => openBox<int>('archive');
  Future<Map<String, DateTime>> archivedRooms() async => {
    for (final item in (await _archive.getAllValues()).entries)
      item.key: DateTime.fromMillisecondsSinceEpoch(item.value),
  };
  Future<void> setArchived(String room, DateTime? at) => at == null
      ? _archive.delete(room)
      : _archive.put(room, at.millisecondsSinceEpoch);
  mx.Box<String> _mediaPaths(String room) => openBox<String>('media:$room');
  Future<Map<String, String>> mediaPaths(String room) =>
      _mediaPaths(room).getAllValues();
  Future<String?> mediaPath(String room, String event) =>
      _mediaPaths(room).get(event);
}
