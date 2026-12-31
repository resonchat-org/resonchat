// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/persistence/account/account_database.dart';

class StickerLibrary {
  StickerLibrary(this._db);
  final AccountDatabase _db;
  late final albums = _db.stickersDao.stickerAlbumsQuery().watch();
  Future<List<StickerAlbum>> listAlbums() =>
      _db.stickersDao.stickerAlbumsQuery().get();
  Stream<List<AlbumSticker>> watchAlbum(int albumId) => _db.stickersDao
      .watchAlbumStickers(albumId)
      .map(
        (rows) => [
          for (final row in rows)
            AlbumSticker(
              albumId: albumId,
              resourceId: row.id,
              image: row.image,
            ),
        ],
      );
  Future<Set<int>> resourceIds(int albumId) =>
      _db.stickersDao.albumResourceIds(albumId);
  Future<int?> saveAlbum(String name, {int? id}) =>
      _db.stickersDao.saveStickerAlbum(name, id: id);
  Future<void> deleteAlbum(int id) => _db.stickersDao.deleteStickerAlbum(id);
  Future<Set<int>> albumIds(int id) => _db.stickersDao.stickerAlbumIds(id);
  Future<void> updateAlbums(int id, Set<int> before, Set<int> after) =>
      _db.stickersDao.updateStickerMemberships(
        id,
        add: after.difference(before),
        remove: before.difference(after),
      );
  Future<StickerSaveResult> save(
    Uint8List bytes,
    String mime,
    Set<int> albumIds,
  ) => _db.stickersDao.addSticker(image: bytes, mime: mime, albumIds: albumIds);
  Future<StickerSaveResult> saveCrop(Uint8List png, int albumId) =>
      save(png, 'image/png', {albumId});
}
