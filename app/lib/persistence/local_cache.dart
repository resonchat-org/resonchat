// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import 'package:resonchat/media/image.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/database.dart';

/// Decode only the first frame. Keep the source revision (e.g. XEP-0153
/// SHA-1) separate from the PNG, whose bytes change during scaling.
Future<Uint8List?> cacheAvatar(
  AppDatabase db,
  String key,
  String revision,
  Uint8List source,
) async {
  final thumbnail = await resizedPng(source, maxSide: avatarThumbnailSide);
  if (thumbnail == null) return null;
  try {
    await db.storeThumbnail(key, revision, thumbnail);
  } catch (error, stack) {
    // Cache writes can race account shutdown or fail on a full disk.
    // The caller can still display the thumbnail it already has.
    Logger('AvatarCache').warning('Thumbnail write failed', error, stack);
  }
  return thumbnail;
}

// The order is the eviction policy. Only disposable snapshots belong here.
// Membership and roster versions are coherent sets, never prune half of one.
enum CacheGroup {
  avatars('avatar_cache', '1', 'length(bytes)'),
  stickers(
    'sticker_resources',
    'id NOT IN (SELECT resource_id FROM sticker_members)',
    'length(image)',
  ),
  annotations(
    'meta',
    "key = 'xmpp_annotations'",
    'length(CAST(value AS BLOB))',
  ),
  profiles('matrix_state', matrixProfileFilter, 'length(CAST(value AS BLOB))'),
  rooms(
    'meta',
    "key GLOB 'room_description:*' OR key GLOB 'room_members:*'",
    'length(CAST(value AS BLOB))',
  ),
  members('matrix_state', matrixMemberFilter, 'length(CAST(value AS BLOB))'),
  roster(
    'roster_entries',
    '1',
    'length(CAST(jid||name||subscription||ask||groups AS BLOB))',
  );

  const CacheGroup(this.table, this.filter, this.size);
  final String table, filter, size;

  Future<int> usage(AppDatabase db) async {
    final row = await db
        .customSelect(
          'SELECT coalesce(sum($size),0) AS total FROM $table WHERE $filter',
        )
        .getSingle();
    return row.read<int>('total');
  }

  Future<void> evict(AppDatabase db, int bytes) => db.transaction(() async {
    if (this == avatars || this == rooms) {
      // REPLACE gives refreshed thumbnails a new rowid.
      await db.customStatement(
        '''DELETE FROM $table WHERE rowid IN (
        SELECT id FROM (
          SELECT rowid AS id, sum($size) OVER (ORDER BY rowid) - $size AS prior
          FROM $table WHERE $filter
        ) WHERE prior < ?
      )''',
        [bytes],
      );
    } else if (this == roster) {
      await db.delete(db.rosterEntries).go();
      await db.deleteMetaValue('roster_version');
      await db.setMetaValue('roster_evicted', '1');
    } else {
      await db.customStatement('DELETE FROM $table WHERE $filter');
      if (this == members) {
        // The live SDK can advance its token again before shutdown.
        await db.setMetaValue('matrix_members_evicted', '1');
      }
    }
  });
}

typedef CacheUsage = Map<CacheGroup, int>;

Future<CacheUsage> cacheUsage(AppDatabase db) async => {
  for (final group in CacheGroup.values) group: await group.usage(db),
};

/// One budget for all accounts. Within each class reclaim from the largest
/// consumer first. The caller owns the account lifecycle lock.
Future<void> enforceCacheLimit(
  Map<String, CacheUsage> usage,
  int limitBytes,
  Future<void> Function(String, CacheGroup, int) evict,
) async {
  var excess = -limitBytes;
  for (final account in usage.values) {
    for (final bytes in account.values) {
      excess += bytes;
    }
  }
  for (final group in CacheGroup.values) {
    if (excess <= 0) return;
    final accounts = usage.keys.toList()
      ..sort((a, b) => usage[b]![group]!.compareTo(usage[a]![group]!));
    for (final id in accounts) {
      if (excess <= 0) return;
      final before = usage[id]![group]!;
      if (before == 0) continue;
      await evict(id, group, excess);
      excess -= before - usage[id]![group]!;
    }
  }
}

// One atomic snapshot per account. Replacing it also removes deleted notes.
extension ContactNoteCache on AppDatabase {
  Future<void> cacheContactNotes(Map<String, String> notes) async {
    try {
      await setMetaValue('xmpp_annotations', jsonEncode(notes));
      onCacheWrite?.call();
    } catch (error, stack) {
      Logger('ContactNoteCache').warning('Snapshot write failed', error, stack);
    }
  }

  Future<String?> cachedContactNote(String peer) async {
    final raw = await metaValue('xmpp_annotations');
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

/// Short-lived session data. Concurrent readers share one request, and
/// failures or unknown values are retried on the next visit.
class SessionCache<K, V> {
  SessionCache({
    this.lifetime = const Duration(minutes: 1),
    this.now = DateTime.now,
  });
  final Duration lifetime;
  final DateTime Function() now;
  final _entries = <K, ({Future<V> request, DateTime? until})>{};

  Future<V> read(K key, Future<V> Function() load) {
    final time = now();
    // Expire on access so cached rooms don't keep timers alive after logout.
    _entries.removeWhere(
      (_, entry) => entry.until != null && !time.isBefore(entry.until!),
    );
    final existing = _entries[key];
    if (existing != null) return existing.request;
    final request = Future<V>.sync(load);
    _entries[key] = (request: request, until: null);
    void complete(V? value) {
      if (!identical(_entries[key]?.request, request)) return;
      if (value == null) {
        _entries.remove(key);
        return;
      }
      _entries[key] = (request: request, until: now().add(lifetime));
      // Bound retained cards, which may include photos. Keep pending reads.
      if (_entries.length > 64) {
        _entries.remove(
          _entries.keys.firstWhere((k) => _entries[k]!.until != null),
        );
      }
    }

    unawaited(
      request.then<void>(complete, onError: (Object _) => complete(null)),
    );
    return request;
  }

  void invalidate(K key) => _entries.remove(key);
}
