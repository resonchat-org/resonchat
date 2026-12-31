// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_link.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/persistence/account/account_database.dart';

class StickersDao extends DatabaseAccessor<AccountDatabase> {
  StickersDao(super.db);

  Selectable<StickerAlbum> stickerAlbumsQuery() =>
      select(attachedDatabase.stickerAlbums)
        ..orderBy([(c) => OrderingTerm.asc(c.id)]);

  Future<int?> saveStickerAlbum(String name, {int? id}) =>
      transaction(() async {
        final label = name.trim();
        if (label.isEmpty || id == defaultStickerAlbumId) return null;
        final existing = await (select(
          attachedDatabase.stickerAlbums,
        )..where((p) => p.name.equals(label))).getSingleOrNull();
        if (existing != null) return existing.id == id ? id : null;
        if (id == null) {
          return into(attachedDatabase.stickerAlbums)
              .insert(StickerAlbumsCompanion.insert(name: label));
        }
        final count =
            await (update(attachedDatabase.stickerAlbums)
                  ..where((p) => p.id.equals(id)))
                .write(StickerAlbumsCompanion(name: Value(label)));
        return count == 1 ? id : null;
      });

  Future<void> deleteStickerAlbum(int id) => transaction(() async {
    if (id == defaultStickerAlbumId) return;
    final removed = await (delete(
      attachedDatabase.stickerAlbumMembers,
    )..where((m) => m.albumId.equals(id))).goAndReturn();
    await (delete(
      attachedDatabase.stickerAlbums,
    )..where((c) => c.id.equals(id))).go();
    for (final entry in removed) {
      await _forgetUnusedResource(entry.resourceId);
    }
  });

  Selectable<StickerResource> _albumStickers(int albumId) =>
      (select(attachedDatabase.stickerResources).join([
              innerJoin(
                attachedDatabase.stickerAlbumMembers,
                attachedDatabase.stickerAlbumMembers.resourceId.equalsExp(
                  attachedDatabase.stickerResources.id,
                ),
                useColumns: false,
              ),
            ])
            ..where(
              attachedDatabase.stickerAlbumMembers.albumId.equals(albumId),
            )
            ..orderBy([
              OrderingTerm.asc(attachedDatabase.stickerAlbumMembers.position),
              OrderingTerm.asc(attachedDatabase.stickerResources.id),
            ]))
          .map((row) => row.readTable(attachedDatabase.stickerResources));

  Stream<List<StickerResource>> watchAlbumStickers([
    int albumId = defaultStickerAlbumId,
  ]) => _albumStickers(albumId).watch();
  Future<List<StickerResource>> albumStickers([
    int albumId = defaultStickerAlbumId,
  ]) => _albumStickers(albumId).get();

  /// Never include items added after the user confirmed publication.
  Future<List<StickerResource>> confirmedAlbumStickers(
    int albumId,
    Set<int> resourceIds,
  ) async =>
      (await albumStickers(albumId))
          .where((row) => resourceIds.contains(row.id))
          .toList();

  Future<Set<int>> albumResourceIds(int albumId) async => {
    for (final row in await (select(
      attachedDatabase.stickerAlbumMembers,
    )..where((m) => m.albumId.equals(albumId))).get())
      row.resourceId,
  };

  Future<Set<int>> stickerAlbumIds(int resourceId) async => {
    for (final row in await (select(
      attachedDatabase.stickerAlbumMembers,
    )..where((m) => m.resourceId.equals(resourceId))).get())
      row.albumId,
  };

  Future<StickerResource?> stickerByHash(String hash) => (select(
    attachedDatabase.stickerResources,
  )..where((s) => s.contentHash.equals(hash))).getSingleOrNull();

  Future<StickerResource?> stickerById(int id) => (select(
    attachedDatabase.stickerResources,
  )..where((s) => s.id.equals(id))).getSingleOrNull();

  Future<StickerResource> outgoingStickerResource(
    OutgoingSticker selection,
  ) async {
    final id = selection.resourceId;
    if (id != null) {
      final saved = await stickerById(id);
      if (saved != null) return saved;
    }
    // Offline sends keep their bytes even if the favorite was removed.
    return stickerResource(selection.bytes, stickerMimeType(selection.bytes));
  }

  Future<StickerResource> stickerResource(Uint8List bytes, String mime) async {
    final hash = await stickerContentHash(bytes);
    return transaction(() async {
      final existing = await stickerByHash(hash);
      if (existing != null) return existing;
      return into(attachedDatabase.stickerResources).insertReturning(
        StickerResourcesCompanion.insert(
          image: bytes,
          mime: mime,
          contentHash: hash,
        ),
      );
    });
  }

  Future<StickerSaveResult> addSticker({
    required Uint8List image,
    required String mime,
    Set<int> albumIds = const {defaultStickerAlbumId},
  }) => transaction(() async {
    if (albumIds.isEmpty) throw ArgumentError.value(albumIds);
    final resource = await stickerResource(image, mime);
    final existing = await stickerAlbumIds(resource.id);
    await _addToAlbums(resource.id, albumIds);
    return StickerSaveResult(
      resourceId: resource.id,
      alreadySaved: existing.containsAll(albumIds),
    );
  });

  Future<void> _addToAlbums(int id, Set<int> add) async {
    final rows = await (select(
      attachedDatabase.stickerAlbums,
    )..where((p) => p.id.isIn(add))).get();
    if (rows.length != add.length) {
      throw StateError('Sticker album removed');
    }
    for (final albumId in add) {
      final max = attachedDatabase.stickerAlbumMembers.position.max();
      final row =
          await (selectOnly(attachedDatabase.stickerAlbumMembers)
                ..addColumns([max])
                ..where(
                  attachedDatabase.stickerAlbumMembers.albumId.equals(albumId),
                ))
              .getSingle();
      await into(attachedDatabase.stickerAlbumMembers).insertOnConflictUpdate(
        StickerAlbumMember(
          albumId: albumId,
          resourceId: id,
          position: (row.read(max) ?? 0) + 1,
        ),
      );
    }
  }

  Future<bool> _hasStickerResource(int id) async =>
      await (selectOnly(attachedDatabase.stickerResources)
            ..addColumns([attachedDatabase.stickerResources.id])
            ..where(attachedDatabase.stickerResources.id.equals(id)))
          .getSingleOrNull() !=
      null;

  /// Apply only the changes made in the picker. Unrelated albums remain intact.
  Future<void> updateStickerMemberships(
    int id, {
    Set<int> add = const {},
    Set<int> remove = const {},
  }) => transaction(() async {
    if (add.isNotEmpty) {
      if (!await _hasStickerResource(id)) throw StateError('Sticker removed');
      await _addToAlbums(id, add);
    }
    if (remove.isNotEmpty) {
      await (delete(
        attachedDatabase.stickerAlbumMembers,
      )..where((m) => m.resourceId.equals(id) & m.albumId.isIn(remove))).go();
      await _forgetUnusedResource(id);
    }
  });

  Future<StickerUpload?> stickerLink({
    required int id,
    required StickerSendKind kind,
    required bool asImage,
    String scope = '',
  }) async {
    final rows =
        await (select(attachedDatabase.stickerUploads)
              ..where(
                (u) =>
                    u.resourceId.equals(id) &
                    u.transport.equals(kind.name) &
                    u.scope.equals(scope),
              )
              ..orderBy([(u) => OrderingTerm.desc(u.asImage.equals(asImage))]))
            .get();
    final now = DateTime.now();
    for (final row in rows) {
      if (stickerLinkUsable(
        url: row.url,
        uploadedAt: row.uploadedAt,
        kind: kind,
        now: now,
      )) {
        return row;
      }
    }
    return null;
  }

  Future<void> rememberStickerLink({
    required int id,
    required StickerSendKind kind,
    required bool asImage,
    required String url,
    required DateTime uploadedAt,
    String scope = '',
    String? fileInfo,
  }) => transaction(() async {
    // The user may have removed the file during the network request.
    if (!await _hasStickerResource(id)) return;
    await into(attachedDatabase.stickerUploads).insertOnConflictUpdate(
      StickerUploadsCompanion.insert(
        resourceId: id,
        transport: kind.name,
        asImage: asImage,
        scope: scope,
        url: url,
        uploadedAt: uploadedAt,
        fileInfo: Value(fileInfo),
      ),
    );
  });

  Future<void> _forgetUnusedResource(int id) async {
    await (delete(attachedDatabase.stickerResources)..where(
          (s) =>
              s.id.equals(id) &
              s.id.isNotInQuery(
                selectOnly(attachedDatabase.stickerAlbumMembers)..addColumns([
                  attachedDatabase.stickerAlbumMembers.resourceId,
                ]),
              ) &
              s.id.isNotInQuery(
                selectOnly(attachedDatabase.stickerAliases)
                  ..addColumns([attachedDatabase.stickerAliases.resourceId]),
              ),
        ))
        .go();
  }

  static const _stickerPacksMetaKey = 'sticker_packs';

  /// Locally remembered XEP-0449 packs, in display order.
  Stream<List<StickerPackRecord>> watchStickerPackRecords() =>
      (select(attachedDatabase.meta)
            ..where((m) => m.key.equals(_stickerPacksMetaKey)))
          .watchSingleOrNull()
          .map((row) => StickerPackRecord.decodeList(row?.value));

  Future<List<StickerPackRecord>> stickerPackRecords() async {
    final raw = await attachedDatabase.metadataDao.metaValue(
      _stickerPacksMetaKey,
    );
    return StickerPackRecord.decodeList(raw);
  }

  Future<void> saveStickerPackRecords(List<StickerPackRecord> records) =>
      attachedDatabase.metadataDao.setMetaValue(
        _stickerPacksMetaKey,
        StickerPackRecord.encodeList(records),
      );

  /// Inserts or replaces a pack by its URI, keeping insertion order.
  Future<void> upsertStickerPackRecord(StickerPackRecord record) =>
      transaction(() async {
        final records = <StickerPackRecord>[...await stickerPackRecords()];
        final index = records.indexWhere((r) => r.uri == record.uri);
        if (index >= 0) {
          records[index] = record;
        } else {
          records.add(record);
        }
        await saveStickerPackRecords(records);
      });

  Future<void> deleteStickerPackRecord(String uri) => transaction(() async {
    final records = <StickerPackRecord>[...await stickerPackRecords()];
    records.removeWhere((r) => r.uri == uri);
    await saveStickerPackRecords(records);
  });

  Future<void> putStickerCache({
    required String key,
    required Uint8List bytes,
    required String mime,
  }) async {
    await transaction(() async {
      final resource = await stickerResource(bytes, mime);
      await into(attachedDatabase.stickerAliases).insertOnConflictUpdate(
        StickerAliasesCompanion.insert(digest: key, resourceId: resource.id),
      );
    });
    attachedDatabase.onCacheWrite?.call();
  }

  Future<({String mime, Uint8List bytes})?> stickerCache(String key) async {
    final row =
        await (select(attachedDatabase.stickerResources).join([
              innerJoin(
                attachedDatabase.stickerAliases,
                attachedDatabase.stickerAliases.resourceId.equalsExp(
                  attachedDatabase.stickerResources.id,
                ),
              ),
            ])..where(attachedDatabase.stickerAliases.digest.equals(key)))
            .getSingleOrNull();
    if (row == null) return null;
    final resource = row.readTable(attachedDatabase.stickerResources);
    return (mime: resource.mime, bytes: resource.image);
  }

  Future<void> deleteStickerCache(String key) => transaction(() async {
    final alias = await (select(
      attachedDatabase.stickerAliases,
    )..where((a) => a.digest.equals(key))).getSingleOrNull();
    if (alias == null) return;
    await delete(attachedDatabase.stickerAliases).delete(alias);
    await _forgetUnusedResource(alias.resourceId);
  });
}
