// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of '../account_database.dart';

/// A single resource may appear in multiple local albums.
class StickerResources extends Table {
  IntColumn get id => integer().autoIncrement()();
  BlobColumn get image => blob()();
  TextColumn get mime => text()();
  TextColumn get contentHash => text().unique()();
}

@UseRowClass(StickerAlbum)
class StickerAlbums extends Table {
  @override
  String get tableName => 'sticker_collections';
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().unique()();
}

class StickerAlbumMembers extends Table {
  @override
  String get tableName => 'sticker_members';
  IntColumn get albumId =>
      integer().named('collection_id').references(StickerAlbums, #id)();
  IntColumn get resourceId => integer().references(StickerResources, #id)();
  IntColumn get position => integer()();
  @override
  Set<Column> get primaryKey => {albumId, resourceId};
}

/// One immutable resource can have different addresses by protocol, mode and room.
class StickerUploads extends Table {
  IntColumn get resourceId => integer().references(
    StickerResources,
    #id,
    onDelete: KeyAction.cascade,
  )();
  TextColumn get transport => text()();
  BoolColumn get asImage => boolean()();
  TextColumn get scope => text()();
  TextColumn get url => text()();
  DateTimeColumn get uploadedAt => dateTime()();
  TextColumn get fileInfo => text().nullable()();

  @override
  Set<Column> get primaryKey => {resourceId, transport, asImage, scope};
}

/// Pack manifests can use different digest algorithms for the same bytes.
class StickerAliases extends Table {
  TextColumn get digest => text()();
  IntColumn get resourceId => integer().references(
    StickerResources,
    #id,
    onDelete: KeyAction.cascade,
  )();
  @override
  Set<Column> get primaryKey => {digest};
}
