// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/persistence/media_store.dart';

enum FileKind {
  images,
  videos,
  audio,
  documents,
  other;

  static FileKind classify(String mime, String name, String path) {
    final type = attachmentMimeType(mime, name, fallback: path);
    if (type.startsWith('image/')) return images;
    if (type.startsWith('video/')) return videos;
    if (type.startsWith('audio/')) return audio;
    if (type.startsWith('text/') ||
        type == 'application/pdf' ||
        type == 'application/msword' ||
        type == 'application/rtf' ||
        type.startsWith('application/vnd.ms-') ||
        type.startsWith('application/vnd.openxmlformats-officedocument.') ||
        type.startsWith('application/vnd.oasis.opendocument.')) {
      return documents;
    }
    return other;
  }
}

typedef StoredFile = ({int bytes, FileKind kind, Set<DownloadKey> references});

enum CacheKind {
  thumbnails,
  avatars,
  stickers,
  other;

  static CacheKind of(CacheGroup group) => switch (group) {
    CacheGroup.thumbnails => thumbnails,
    CacheGroup.avatars => avatars,
    CacheGroup.stickers => stickers,
    _ => other,
  };
}

class AccountStorage {
  AccountStorage(this.cache, this.files);
  final CacheUsage cache;
  int get cacheBytes => cache.values.fold(0, (a, b) => a + b);
  final Map<String, StoredFile> files;

  /// A shared copy can only be removed when the entire selection owns it.
  Iterable<MapEntry<String, StoredFile>> inChat(String? chat) =>
      files.entries.where(
        (entry) =>
            chat == null ||
            entry.value.references.every((ref) => ref.chat == chat),
      );
}

class _Index {
  final references = <String, Set<DownloadKey>>{};
  final kinds = <String, FileKind>{};
  final protected = <String>{};

  void add(String path, String chat, String event) {
    (references[path] ??= {}).add((chat: chat, event: event));
  }
}

Future<_Index> _index(
  AccountDatabase db,
  ProtocolId protocol, {
  required bool classify,
}) async {
  final index = _Index();
  final events = protocol == ProtocolId.matrix && classify
      ? DriftMatrixStore(db).openBox<Map>('box_events')
      : null;
  await for (final page in db.downloadsDao.pages()) {
    for (final row in page) {
      index.add(row.path, row.chat, row.event);
    }
    if (protocol == ProtocolId.xmpp) {
      final m = db.messages;
      final rows =
          await (db.selectOnly(m)
                ..addColumns([
                  m.id,
                  m.chatJid,
                  m.incoming,
                  m.sendStatus,
                  if (classify) ...[m.mediaMime, m.mediaName],
                ])
                ..where(m.id.isIn(page.map((d) => int.parse(d.event)))))
              .get();
      final byId = {for (final row in rows) row.read(m.id)!.toString(): row};
      for (final download in page) {
        final row = byId[download.event];
        if (row == null || row.read(m.chatJid) != download.chat) {
          index.protected.add(download.path);
          continue;
        }
        final status = row.read(m.sendStatus)!;
        if (!row.read(m.incoming)! &&
            (MessageSendStatus.isPending(status) ||
                status == MessageSendStatus.sendFailed)) {
          index.protected.add(download.path);
        }
        if (classify) {
          index.kinds[download.path] ??= FileKind.classify(
            row.read(m.mediaMime)!,
            row.read(m.mediaName)!,
            download.path,
          );
        }
      }
      continue;
    }
    if (events == null) continue;
    final batch = await events.getAll([
      for (final row in page) mx.TupleKey(row.chat, row.event).toString(),
    ]);
    for (final (i, event) in batch.indexed) {
      final path = page[i].path;
      final content = event?['content'];
      final info = content is Map ? content['info'] : null;
      final mime = info is Map ? info['mimetype'] : null;
      final name = content is Map
          ? content['filename'] ?? content['body']
          : null;
      final type = FileKind.classify(
        mime is String ? mime : '',
        name is String ? name : '',
        path,
      );
      index.kinds[path] = type != FileKind.other
          ? type
          : switch (content is Map ? content['msgtype'] : null) {
              'm.image' => FileKind.images,
              'm.video' => FileKind.videos,
              'm.audio' => FileKind.audio,
              _ => FileKind.other,
            };
    }
  }
  return index;
}

Future<AccountStorage> inspectStorage(
  AccountDatabase db,
  ProtocolId protocol,
  MediaStore media,
  CacheUsage cache,
) async {
  final index = await _index(db, protocol, classify: true);
  final files = <String, StoredFile>{};
  for (final path in index.references.keys) {
    if (index.protected.contains(path)) continue;
    final bytes = await media.storedSize(path);
    if (bytes == null) continue;
    files[path] = (
      bytes: bytes,
      kind: index.kinds[path]!,
      references: index.references[path]!,
    );
  }
  return AccountStorage(cache, files);
}

/// Recheck the snapshot before unlinking. A download or a new reference
/// created while the user reviewed the confirmation must survive.
Future<bool> clearStorage(
  AccountDatabase db,
  ProtocolId protocol,
  MediaStore media,
  Map<String, StoredFile> files, {
  Iterable<CacheGroup> clearCache = const [],
}) async {
  var complete = true;
  for (final group in clearCache) {
    final bytes = await group.usage(db);
    if (bytes > 0) await group.evict(db, bytes);
  }
  if (files.isEmpty) return complete;
  final removed = <String>{};
  await db.transaction(() async {
    final index = await _index(db, protocol, classify: false);
    for (final entry in files.entries) {
      final path = entry.key;
      final refs = index.references[path];
      if (refs == null) continue;
      if (index.protected.contains(path) ||
          !entry.value.references.containsAll(refs)) {
        complete = false;
        continue;
      }
      try {
        await media.removeStoredFile(path);
        removed.add(path);
      } catch (_) {
        complete = false;
      }
    }
    await db.downloadsDao.removePaths(removed);
  });
  if (removed.isNotEmpty) db.onMediaRemoved?.call(removed);
  return complete;
}
