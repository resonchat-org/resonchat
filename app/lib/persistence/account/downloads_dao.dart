// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/media_store.dart';

typedef DownloadKey = ({String chat, String event});

DownloadKey xmppDownloadKey(String chat, int localId) =>
    (chat: chat, event: localId.toString());

extension MessageDownloadKey on Message {
  DownloadKey get downloadKey => xmppDownloadKey(chatJid, id);
}

class DownloadsDao extends DatabaseAccessor<AccountDatabase> {
  DownloadsDao(super.db);

  $MessageDownloadsTable get _table => attachedDatabase.messageDownloads;

  Future<String?> path(DownloadKey key) async {
    final query = select(_table)
      ..where((d) => d.chat.equals(key.chat) & d.event.equals(key.event));
    return (await query.getSingleOrNull())?.path;
  }

  Future<Map<String, String>> paths(String chat) async {
    final rows = await (select(
      _table,
    )..where((d) => d.chat.equals(chat))).get();
    return {for (final row in rows) row.event: row.path};
  }

  Future<void> put(DownloadKey key, String path, {MediaFacts? facts}) async {
    if (key.chat.isEmpty || key.event.isEmpty || path.isEmpty) {
      throw const FormatException('Invalid download');
    }
    // A new reference inherits the immutable file's metadata. Aggregation
    // also yields one row for a new path, with nulls for unknown fields.
    await customUpdate(
      '''INSERT INTO message_downloads(chat,event,path,size,duration_ms,width,height)
      SELECT ?,?,?,coalesce(max(size),?),coalesce(max(duration_ms),?),max(width),max(height)
      FROM message_downloads WHERE path=?3
      ON CONFLICT(chat,event) DO UPDATE SET
        path=excluded.path, size=excluded.size, duration_ms=excluded.duration_ms,
        width=excluded.width, height=excluded.height WHERE path<>excluded.path''',
      variables: [
        Variable(key.chat),
        Variable(key.event),
        Variable(path),
        Variable<int>(facts?.size),
        Variable<int>(facts?.durationMs),
      ],
      updates: {_table},
    );
  }

  /// Resolve the owning message inside the same transaction as publication.
  /// A competing download may have won, or the history may have been cleared.
  Future<String?> attach(
    MediaStore media,
    String candidate,
    FutureOr<DownloadKey?> Function() resolve, {
    MediaFacts? facts,
  }) async {
    String? retained;
    try {
      retained = await transaction(() async {
        final key = await resolve();
        if (key == null) return null;
        final existing = await path(key);
        if (existing != null && media.existsSync(existing)) return existing;
        await put(key, candidate, facts: facts);
        return candidate;
      });
      return retained;
    } finally {
      if (retained != candidate) await media.deletePath(candidate);
    }
  }

  Stream<List<MessageDownload>> pages() async* {
    int? cursor;
    while (true) {
      final query = select(_table).addColumns([_table.rowId])
        ..orderBy([OrderingTerm.asc(_table.rowId)])
        ..limit(128);
      if (cursor != null) query.where(_table.rowId.isBiggerThanValue(cursor));
      final rows = await query.get();
      if (rows.isEmpty) return;
      cursor = rows.last.read(_table.rowId)!;
      yield [for (final row in rows) row.readTable(_table)];
    }
  }

  Iterable<Iterable<String>> _chunks(Iterable<String> paths) sync* {
    final items = paths.toList();
    for (var i = 0; i < items.length; i += 500) {
      yield items.skip(i).take(500);
    }
  }

  /// Check after the owning rows have been deleted, before committing.
  Future<List<String>> unreferenced(List<String> candidates) async {
    final remaining = candidates.toSet();
    for (final chunk in _chunks(candidates)) {
      final retained =
          await (selectOnly(_table, distinct: true)
                ..addColumns([_table.path])
                ..where(_table.path.isIn(chunk)))
              .map((r) => r.read(_table.path)!)
              .get();
      remaining.removeAll(retained);
    }
    return remaining.toList();
  }

  Future<void> removePaths(Set<String> paths) async {
    for (final chunk in _chunks(paths)) {
      await (delete(_table)..where((d) => d.path.isIn(chunk))).go();
    }
  }

  Future<List<String>> clear() => transaction(() async {
    final paths = await (selectOnly(
      _table,
      distinct: true,
    )..addColumns([_table.path])).map((r) => r.read(_table.path)!).get();
    await delete(_table).go();
    return paths;
  });
}
