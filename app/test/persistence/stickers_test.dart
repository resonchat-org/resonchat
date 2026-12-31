// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/sticker_link.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/local_cache.dart';

void main() {
  test(
    'v2 saves enter the default pack without promoting cache entries',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) => raw.execute('''
 CREATE TABLE sticker_resources(id INTEGER PRIMARY KEY,image BLOB,mime TEXT,content_hash TEXT,position INTEGER);
 INSERT INTO sticker_resources VALUES(12,X'FF','image/png','saved',3),(13,X'AB','image/png','cache',NULL);
 CREATE TABLE matrix_state(bucket TEXT,key TEXT,value TEXT);
 CREATE TABLE chats(jid TEXT PRIMARY KEY);
 CREATE TABLE messages(id INTEGER PRIMARY KEY, chat_jid TEXT, stanza_id TEXT, room_stanza_id TEXT);
 PRAGMA user_version=2;
 '''),
        ),
      );
      addTearDown(db.close);
      expect((await db.albumStickers()).single.id, 12);
      expect(await db.stickerAlbumIds(13), isEmpty);
      expect((await db.stickerById(13))!.image, [171]);
    },
  );

  test('saving into multiple packs shares bytes and removes only selected memberships', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final cats = (await db.saveStickerAlbum('Cats'))!;
    final pets = (await db.saveStickerAlbum('Pets'))!;
    expect(await db.saveStickerAlbum(' Cats '), isNull);
    final bytes = Uint8List.fromList([8, 9]);
    final saved = await db.addSticker(
      image: bytes,
      mime: 'image/png',
      albumIds: {cats, pets},
    );
    expect(await db.albumStickers(), isEmpty);
    expect(await db.stickerAlbumIds(saved.resourceId), {cats, pets});
    await db.updateStickerMemberships(
      saved.resourceId,
      add: {1},
      remove: {pets},
    );
    expect(await db.albumResourceIds(pets), isEmpty);
    expect(await db.saveStickerAlbum('Kittens', id: cats), cats);
    await db.deleteStickerAlbum(1);
    await db.deleteStickerAlbum(cats);
    expect((await db.albumStickers()).single.id, saved.resourceId);
    expect(await db.stickerAlbumIds(saved.resourceId), {1});
    expect(await db.select(db.stickerResources).get(), hasLength(1));
    await db.updateStickerMemberships(saved.resourceId, remove: {1});
    expect(await db.stickerById(saved.resourceId), isNull);
  });

  test(
    'v1 favorites retain their IDs, order and isolated upload slots',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute('''
        CREATE TABLE stickers(id INTEGER PRIMARY KEY, image BLOB, mime TEXT, content_hash TEXT, position INTEGER,
          plain_url TEXT,plain_uploaded_at INTEGER,omemo_url TEXT,omemo_uploaded_at INTEGER,pq_url TEXT,pq_uploaded_at INTEGER);
        INSERT INTO stickers VALUES(27,X'AA','image/png','oldhash',5,
           'https://example/image',1600000000,'aesgcm://example/k',1700000000,'',NULL);
        CREATE TABLE matrix_state(bucket TEXT,key TEXT,value TEXT);
        CREATE TABLE chats(jid TEXT PRIMARY KEY);
        CREATE TABLE messages(id INTEGER PRIMARY KEY, chat_jid TEXT, stanza_id TEXT, room_stanza_id TEXT);
        PRAGMA user_version=1;
      ''');
          },
        ),
      );
      addTearDown(db.close);
      final row = (await db.albumStickers()).single;
      expect(row.id, 27);
      expect(
        (await db.select(db.stickerAlbumMembers).get()).single.position,
        5,
      );
      expect(row.image, [170]);
      final uploads = await db.select(db.stickerUploads).get();
      expect(
        uploads.map((u) => u.transport),
        unorderedEquals(['plain', 'omemo']),
      );
      expect(uploads.every((u) => u.resourceId == 27 && u.asImage), isTrue);
    },
  );

  test('pack cache and saved originals share one resource, saved survives eviction', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final bytes = Uint8List.fromList([1, 2, 3]);
    await db.putStickerCache(key: 'pack', bytes: bytes, mime: 'image/png');
    expect(await db.albumStickers(), isEmpty);
    expect(await CacheGroup.stickers.usage(db), 3);
    final saved = await db.addSticker(image: bytes, mime: 'image/png');
    expect(await db.select(db.stickerResources).get(), hasLength(1));
    expect(await CacheGroup.stickers.usage(db), 0);
    await CacheGroup.stickers.evict(db, 100);
    expect((await db.stickerCache('pack'))!.bytes, bytes);
    await db.updateStickerMemberships(saved.resourceId, remove: {1});
    expect(await db.albumStickers(), isEmpty);
    await CacheGroup.stickers.evict(db, 100);
    expect(await db.stickerCache('pack'), isNull);
    expect(await db.select(db.stickerAliases).get(), isEmpty);
  });

  test(
    'a saved sticker starts with empty links and updates one mode',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final image = Uint8List.fromList(const [1, 2, 3, 4]);
      final saved = await db.addSticker(image: image, mime: 'image/png');
      expect(saved.alreadySaved, isFalse);
      final id = saved.resourceId;
      final stored = await db.stickerById(id);
      expect(stored, isNotNull);
      expect(stored!.contentHash, await stickerContentHash(image));
      expect(await db.select(db.stickerUploads).get(), isEmpty);

      final again = await db.addSticker(image: image, mime: 'image/jpeg');
      expect(again.alreadySaved, isTrue);
      expect(again.resourceId, id);
      expect((await db.stickerById(id))!.mime, 'image/png');

      final other = await db.addSticker(
        image: Uint8List.fromList(const [9, 9, 9]),
        mime: 'image/png',
      );
      expect(other.alreadySaved, isFalse);
      expect(other.resourceId, isNot(id));

      final moved = await db.addSticker(image: image, mime: 'image/png');
      expect(moved.alreadySaved, isTrue);
      final order = await db.watchAlbumStickers().first;
      expect(order.map((s) => s.id).toList(), [other.resourceId, id]);
      await db.updateStickerMemberships(other.resourceId, remove: {1});

      final at = DateTime.now().subtract(const Duration(hours: 1));
      Future<StickerUpload?> link(
        StickerSendKind kind, {
        bool asImage = true,
        String scope = '',
      }) => db.stickerLink(id: id, kind: kind, asImage: asImage, scope: scope);
      await db.rememberStickerLink(
        id: id,
        kind: StickerSendKind.omemo,
        asImage: true,
        url: 'aesgcm://files.example/a#k',
        uploadedAt: at,
      );
      expect(
        (await link(StickerSendKind.omemo))!.url,
        'aesgcm://files.example/a#k',
      );
      expect(await link(StickerSendKind.pq), isNull);
      expect(await link(StickerSendKind.plain), isNull);
      await db.rememberStickerLink(
        id: id,
        kind: StickerSendKind.matrix,
        asImage: true,
        url: 'mxc://example/image',
        uploadedAt: at,
      );
      expect(
        (await link(StickerSendKind.matrix, asImage: false))!.url,
        'mxc://example/image',
      );
      expect(await link(StickerSendKind.matrixEncrypted), isNull);
      await db.rememberStickerLink(
        id: id,
        kind: StickerSendKind.matrixEncrypted,
        scope: 'room1',
        asImage: true,
        url: 'mxc://example/file',
        uploadedAt: at,
        fileInfo: '{}',
      );
      expect(
        await link(StickerSendKind.matrixEncrypted, scope: 'room2'),
        isNull,
      );
      await db.rememberStickerLink(
        id: id,
        kind: StickerSendKind.matrix,
        asImage: false,
        url: 'mxc://example/sticker',
        uploadedAt: at,
      );
      expect((await link(StickerSendKind.matrix))!.url, 'mxc://example/image');
      expect(
        (await link(StickerSendKind.matrix, asImage: false))!.url,
        'mxc://example/sticker',
      );
      await db.updateStickerMemberships(id, remove: {1});
      expect(await db.stickerById(id), isNull);
      expect(await db.select(db.stickerUploads).get(), isEmpty);
    },
  );

  test(
    'concurrent pack imports and removals preserve unrelated records',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const publisher = 'alice@example.org';
      StickerPackRecord record(String id) => StickerPackRecord(
        pack: StickerPack(
          uri: buildPackUri(publisher: publisher, itemId: id)!,
          publisher: publisher,
          node: kStickerPubsubNode,
          itemId: id,
          name: id,
        ),
      );
      final cats = record('Cats123456');
      final dogs = record('Dogs123456');
      final birds = record('Birds123456');
      await Future.wait([
        db.upsertStickerPackRecord(cats),
        db.upsertStickerPackRecord(dogs),
      ]);
      await Future.wait([
        db.deleteStickerPackRecord(cats.uri),
        db.upsertStickerPackRecord(birds),
      ]);
      expect(
        (await db.stickerPackRecords()).map((r) => r.uri),
        unorderedEquals([dogs.uri, birds.uri]),
      );
    },
  );

  test(
    'sticker packs and cached bytes round trip through the database',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final uri = buildPackUri(
        publisher: 'romeo@montague.lit',
        itemId: 'EpRv28DHHzFrE4zd+xaNpVb4',
      )!;
      final item = StickerItem(
        id: 'one',
        description: '😘',
        mediaType: 'image/png',
        size: 4,
        width: 512,
        height: 512,
        integrity: const StickerIntegrity(
          algorithm: 'sha-256',
          value: 'gw+6xdCgOcvCYSKuQNrXH33lV9NMzuDf/s0huByCDsY=',
        ),
        sources: const ['https://download.montague.lit/kiss.png'],
      );
      final record = StickerPackRecord(
        pack: StickerPack(
          uri: uri,
          publisher: 'romeo@montague.lit',
          node: kStickerPubsubNode,
          itemId: 'EpRv28DHHzFrE4zd+xaNpVb4',
          name: 'Marsey',
          summary: 'Cats',
          items: [item],
          hashValue: 'EpRv28DHHzFrE4zd+xaNpVb4jbu4s74XtioExNjQzZ0=',
        ),
        imported: true,
        sourceUri: uri,
      );
      await db.upsertStickerPackRecord(record);
      final loaded = await db.stickerPackRecords();
      expect(loaded, hasLength(1));
      expect(loaded.single.pack.name, 'Marsey');
      expect(loaded.single.imported, isTrue);
      expect(loaded.single.pack.items.single.description, '😘');
      expect(loaded.single.pack.items.single.width, 512);
      expect(loaded.single.pack.items.single.sources, item.sources);
      expect(
        loaded.single.pack.items.single.integrity!.value,
        item.integrity!.value,
      );

      final updated = record.copyWith(
        own: true,
        pack: record.pack.copyWith(name: 'Marsey 2'),
      );
      await db.upsertStickerPackRecord(updated);
      final afterUpdate = await db.stickerPackRecords();
      expect(afterUpdate, hasLength(1));
      expect(afterUpdate.single.pack.name, 'Marsey 2');
      expect(afterUpdate.single.own, isTrue);

      final watched = db.watchStickerPackRecords().first;
      expect((await watched).length, 1);
      await db.deleteStickerPackRecord(uri);
      expect(await db.stickerPackRecords(), isEmpty);

      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      await db.putStickerCache(
        key: 'sha-256:abc',
        bytes: bytes,
        mime: 'image/png',
      );
      final cached = await db.stickerCache('sha-256:abc');
      expect(cached, isNotNull);
      expect(cached!.bytes, bytes);
      expect(cached.mime, 'image/png');
      await db.deleteStickerCache('sha-256:abc');
      expect(await db.stickerCache('sha-256:abc'), isNull);
    },
  );
}
