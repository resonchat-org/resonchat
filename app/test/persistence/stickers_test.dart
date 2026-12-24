// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_link.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';

void main() {
  test(
    'a saved sticker starts with empty links and updates one mode',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final image = Uint8List.fromList(const [1, 2, 3, 4]);
      final saved = await db.addSticker(image: image, mime: 'image/png');
      expect(saved.hashMatched, isFalse);
      final id = saved.id;
      final stored = await db.stickerById(id);
      expect(stored, isNotNull);
      expect(stored!.contentHash, await stickerContentHash(image));
      expect(stored.plainUrl, isEmpty);
      expect(stored.omemoUrl, isEmpty);
      expect(stored.pqUrl, isEmpty);
      expect(stored.plainUploadedAt, isNull);
      expect(stored.omemoUploadedAt, isNull);
      expect(stored.pqUploadedAt, isNull);

      final again = await db.addSticker(image: image, mime: 'image/jpeg');
      expect(again.hashMatched, isTrue);
      expect(again.id, id);
      expect((await db.stickerById(id))!.mime, 'image/png');

      final other = await db.addSticker(
        image: Uint8List.fromList(const [9, 9, 9]),
        mime: 'image/png',
      );
      expect(other.hashMatched, isFalse);
      expect(other.id, isNot(id));

      final moved = await db.addSticker(image: image, mime: 'image/png');
      expect(moved.hashMatched, isTrue);
      final order = await db.watchStickers().first;
      expect(order.map((s) => s.id).toList(), [other.id, id]);
      await db.deleteSticker(other.id);

      final at = DateTime(2026, 1, 2, 3, 4, 5);
      await db.rememberStickerLink(
        id: id,
        kind: StickerSendKind.omemo,
        url: 'aesgcm://files.example/a#k',
        uploadedAt: at,
      );
      final after = (await db.stickerById(id))!;
      expect(after.omemoUrl, 'aesgcm://files.example/a#k');
      expect(after.omemoUploadedAt, at);
      expect(after.plainUrl, isEmpty);
      expect(after.pqUrl, isEmpty);
      expect(after.plainUploadedAt, isNull);
      expect(after.pqUploadedAt, isNull);

      await db.deleteSticker(id);
      expect(await db.stickerById(id), isNull);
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
