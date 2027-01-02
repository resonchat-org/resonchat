// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:moxxmpp/moxxmpp.dart' hide StickerPack;

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_link.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/media/http_files.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_service.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_xml.dart';

class _FakePubSub extends Fake implements PubSubManager {
  final items = <String, PubSubItem>{};
  final published = <(String, XMLNode, String?)>[];
  final retracted = <String>[];
  var throwOnGet = false;

  @override
  Future<Result<PubSubError, PubSubItem>> getItem(
    JID jid,
    String node,
    String id,
  ) async {
    if (throwOnGet) {
      throw StateError('offline');
    }
    final item = items['${jid.toBare()}|$node|$id'];
    if (item == null) {
      return Result<PubSubError, PubSubItem>(UnknownPubSubError());
    }
    return Result<PubSubError, PubSubItem>(item);
  }

  @override
  Future<Result<PubSubError, bool>> publish(
    JID jid,
    String node,
    XMLNode payload, {
    String? id,
    PubSubPublishOptions? options,
  }) async {
    published.add(('${jid.toBare()}|$node|${id ?? ''}', payload, id));
    return const Result<PubSubError, bool>(true);
  }

  @override
  Future<Result<PubSubError, bool>> retract(
    JID host,
    String node,
    String itemId, {
    bool notify = false,
  }) async {
    retracted.add('${host.toBare()}|$node|$itemId');
    return const Result<PubSubError, bool>(true);
  }
}

class _FakeHttpFiles extends Fake implements HttpFileService {
  final sources = <String, Uint8List>{};
  final fetched = <String>[];
  final stored = <(Uint8List, String?)>[];
  final opaqueRequests = <bool>[];

  @override
  Future<Uint8List> fetchBytes(String url, {int? maxBytes}) async {
    fetched.add(url);
    final bytes = sources[url];
    if (bytes == null) throw StateError('404');
    return bytes;
  }

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<UploadedFile> uploadBytes(
    Uint8List clear, {
    required String fileName,
    required bool encrypt,
    bool opaque = false,
    String? mimeOverride,
    void Function(int sent, int total)? onProgress,
  }) async {
    opaqueRequests.add(opaque);
    uploads.add(clear);
    return UploadedFile(
      shareUrl: encrypt
          ? 'aesgcm://upload.example/$fileName#${List<String>.filled(44, 'ab').join()}'
          : 'https://upload.example/$fileName',
      mime: mimeOverride ?? 'image/png',
      fileName: fileName,
      size: clear.length,
      encrypted: encrypt,
    );
  }

  final uploads = <Uint8List>[];

  @override
  Future<CachedMedia> cacheLocalBytes(
    Uint8List bytes, {
    String? preferredName,
  }) async {
    stored.add((bytes, preferredName));
    return CachedMedia('cache://${preferredName ?? 'file'}');
  }
}

class _FakeXmpp extends Fake implements XmppService {
  _FakeXmpp(this._pubsub, this._httpFiles);

  final _FakePubSub _pubsub;
  final _FakeHttpFiles _httpFiles;

  @override
  String? get myJid => 'romeo@montague.lit';

  @override
  PubSubManager? get pubsub => _pubsub;

  @override
  HttpFileService get httpFiles => _httpFiles;
}

Uint8List _pngBytes() => Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  // Empty IHDR chunk; sniffStickerFormat only needs the PNG signature and
  // chunk walk, not a decodable image.
  0,
  0,
  0,
  0,
  ...'IHDR'.codeUnits,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
]);

void main() {
  late AccountDatabase db;
  late _FakePubSub pubsub;
  late _FakeHttpFiles http;
  late StickerPackService service;

  setUp(() {
    db = AccountDatabase(NativeDatabase.memory());
    pubsub = _FakePubSub();
    http = _FakeHttpFiles();
    service = StickerPackService(db, _FakeXmpp(pubsub, http));
  });

  tearDown(() => db.close());

  test('publishing never converts an unsuitable original', () async {
    final original = img.encodePng(img.Image(width: 40, height: 8));
    final saved = await db.stickersDao.addSticker(
      image: original,
      mime: 'image/png',
    );
    final resource = (await db.stickersDao.stickerById(saved.resourceId))!;
    final result = await service.publishStickerAlbum(
      albumId: 1,
      name: 'Test',
      resourceIds: {resource.id},
    );
    expect(result.failure, StickerPackFailure.noSafeStickers);
    expect(http.uploads, isEmpty);
    expect(pubsub.published, isEmpty);
    expect((await db.stickersDao.albumStickers()).single.image, original);
    expect(await db.select(db.stickerResources).get(), hasLength(1));
  });

  test('encrypted sticker uploads use an opaque upload name', () async {
    final saved = await db.stickersDao.addSticker(
      image: _pngBytes(),
      mime: 'image/png',
    );
    final resource = (await db.stickersDao.stickerById(saved.resourceId))!;

    expect(
      await service.uploadResource(resource, StickerSendKind.pq),
      isNotNull,
    );
    expect(http.opaqueRequests, [true]);
  });

  test(
    'publishing intersects the confirmed selection with the named pack',
    () async {
      final albumId = (await db.stickersDao.saveStickerAlbum('Cats'))!;
      final bytes = img.encodePng(img.Image(width: 12, height: 12));
      final chosen = await db.stickersDao.addSticker(
        image: bytes,
        mime: 'image/png',
        albumIds: {albumId},
      );
      final private = await db.stickersDao.addSticker(
        image: img.encodePng(img.Image(width: 10, height: 10)),
        mime: 'image/png',
      );
      await db.stickersDao.addSticker(
        image: img.encodePng(img.Image(width: 11, height: 11)),
        mime: 'image/png',
        albumIds: {albumId},
      );
      final result = await service.publishStickerAlbum(
        albumId: albumId,
        name: 'Cats',
        resourceIds: {chosen.resourceId, private.resourceId},
      );
      expect(result.ok, isTrue);
      expect(http.uploads.single, bytes);
      expect(result.record!.pack.items, hasLength(1));
    },
  );

  test('rectangular image and sticker reuse the exact same upload', () async {
    final original = img.encodePng(img.Image(width: 12, height: 8));
    final saved = await db.stickersDao.addSticker(
      image: original,
      mime: 'image/png',
    );
    final resource = (await db.stickersDao.stickerById(saved.resourceId))!;
    await service.uploadResource(resource, StickerSendKind.plain);
    final prepared = await service.prepareLocalSticker(resource);
    expect((prepared!.width, prepared.height), (12, 8));
    final result = await service.publishStickerAlbum(
      albumId: 1,
      name: 'Test',
      resourceIds: {resource.id},
    );
    expect(result.ok, isTrue);
    expect(http.uploads.single, original);
    expect(
      await service.bytesForItem(result.record!.pack.items.single),
      original,
    );
    expect(http.fetched, isEmpty);
    expect(http.uploads, hasLength(1));
  });

  test(
    'imports an open pack, copies it to our PEP node and keeps order',
    () async {
      const sourcePublisher = 'mercutio@shakespeare.lit';
      const itemId = 'EpRv28DHHzFrE4zd+xaNpVb4';
      final sourceUri = buildPackUri(
        publisher: sourcePublisher,
        itemId: itemId,
      )!;
      pubsub.items['$sourcePublisher|$kStickerPubsubNode|$itemId'] = PubSubItem(
        id: itemId,
        node: kStickerPubsubNode,
        payload: XMLNode.fromString('''
<pack xmlns='urn:xmpp:stickers:0'>
  <name>Marsey</name>
  <summary>Cats</summary>
  <item>
    <file xmlns='urn:xmpp:file:metadata:0'>
      <media-type>image/png</media-type>
      <desc>😘</desc>
      <size>4</size>
      <dimensions>512x512</dimensions>
      <hash xmlns='urn:xmpp:hashes:2' algo='sha-256'>gw+6xdCgOcvCYSKuQNrXH33lV9NMzuDf/s0huByCDsY=</hash>
    </file>
    <sources xmlns='urn:xmpp:sfs:0'>
      <url-data xmlns='http://jabber.org/protocol/url-data' target='https://download.montague.lit/kiss.png' />
    </sources>
  </item>
</pack>
'''),
      );

      final result = await service.importFromUri(sourceUri);
      expect(result.ok, isTrue);
      expect(result.failure, isNull);
      expect(result.publishedCopy, isTrue);
      final record = result.record!;
      expect(record.imported, isTrue);
      expect(record.own, isTrue);
      expect(record.sourceUri, sourceUri);
      expect(record.pack.publisher, 'romeo@montague.lit');
      expect(record.pack.itemId, itemId);
      expect(record.pack.name, 'Marsey');
      expect(pubsub.published, hasLength(1));
      expect(pubsub.published.single.$1, contains(kStickerPubsubNode));
      expect(pubsub.published.single.$2.tag, 'pack');

      final stored = await service.records();
      expect(stored.single.uri, record.uri);
    },
  );

  test('refuses a restricted pack without storing it', () async {
    const publisher = 'mercutio@shakespeare.lit';
    const itemId = 'RestrictedPack01';
    final uri = buildPackUri(publisher: publisher, itemId: itemId)!;
    pubsub.items['$publisher|$kStickerPubsubNode|$itemId'] = PubSubItem(
      id: itemId,
      node: kStickerPubsubNode,
      payload: XMLNode.fromString('''
<pack xmlns='urn:xmpp:stickers:0'>
  <name>Nope</name>
  <restricted />
  <item>
    <file xmlns='urn:xmpp:file:metadata:0'>
      <media-type>image/png</media-type>
      <desc>🙂</desc>
      <dimensions>512x512</dimensions>
    </file>
    <sources xmlns='urn:xmpp:sfs:0' />
  </item>
</pack>
'''),
    );
    final result = await service.importFromUri(uri);
    expect(result.ok, isFalse);
    expect(result.failure, StickerPackFailure.protectedPack);
    expect(await service.records(), isEmpty);
    expect(pubsub.published, isEmpty);
  });

  test('fetches, verifies and caches sticker bytes by integrity key', () async {
    final bytes = _pngBytes();
    final hash = await stickerSha256Base64(bytes);
    final item = StickerItem(
      id: 'one',
      description: '😘',
      mediaType: 'image/png',
      size: bytes.length,
      width: 512,
      height: 512,
      integrity: StickerIntegrity(algorithm: 'sha-256', value: hash),
      sources: const ['https://download.montague.lit/kiss.png'],
    );
    http.sources[item.sources.first] = bytes;
    final first = await service.bytesForItem(item);
    expect(first, bytes);
    expect(http.fetched, [item.sources.first]);
    final key = stickerIntegrityKey(item)!;
    expect((await db.stickersDao.stickerCache(key))!.bytes, bytes);

    final second = await service.bytesForItem(item);
    expect(second, bytes);
    expect(http.fetched, hasLength(1));
  });

  test('cached and concurrently loaded bytes respect each manifest and preview limit', () async {
    final bytes = _pngBytes();
    final hash = await stickerSha256Base64(bytes);
    const url = 'https://example.org/cat';
    http.sources[url] = bytes;
    StickerItem item(int width, {bool hashed = true}) => StickerItem(
      id: 'cat',
      description: 'cat',
      width: width,
      height: 32,
      size: bytes.length,
      mediaType: 'image/png',
      integrity: hashed
          ? StickerIntegrity(algorithm: 'sha-256', value: hash)
          : null,
      sources: const [url],
    );
    expect(
      await service.bytesForItem(item(32), maxBytes: bytes.length - 1),
      isNull,
    );
    expect(http.fetched, isEmpty);
    final results = await Future.wait([
      service.bytesForItem(item(32, hashed: false)),
      service.bytesForItem(item(0, hashed: false)),
    ]);
    expect(results.first, bytes);
    expect(results.last, isNull);
    expect(http.fetched, hasLength(1));
    expect(await service.bytesForItem(item(32)), bytes);
    expect(await service.bytesForItem(item(0)), isNull);
    expect(await service.bytesForItem(item(32), maxBytes: 0), isNull);
    expect(http.fetched, hasLength(2));
  });

  test('rejects bytes that do not match the published hash', () async {
    final bytes = _pngBytes();
    final item = StickerItem(
      id: 'one',
      description: '😘',
      mediaType: 'image/png',
      size: bytes.length,
      width: 512,
      height: 512,
      integrity: const StickerIntegrity(
        algorithm: 'sha-256',
        value: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      ),
      sources: const ['https://download.montague.lit/kiss.png'],
    );
    http.sources[item.sources.first] = bytes;
    expect(await service.bytesForItem(item), isNull);
    expect(http.fetched, hasLength(1));
  });

  test(
    'hydrates a sticker message into the media store and removes packs',
    () async {
      final bytes = _pngBytes();
      final hash = await stickerSha256Base64(bytes);
      final meta = StickerMessageMeta(
        algorithm: 'sha-256',
        hashValue: hash,
        mediaType: 'image/png',
        description: '😘',
        size: bytes.length,
        width: 512,
        height: 512,
      );
      http.sources['https://download.montague.lit/kiss.png'] = bytes;
      final record = StickerPackRecord(
        pack: StickerPack(
          uri: buildPackUri(
            publisher: 'romeo@montague.lit',
            itemId: 'Pack12345678',
          )!,
          publisher: 'romeo@montague.lit',
          node: kStickerPubsubNode,
          itemId: 'Pack12345678',
          name: 'Mine',
        ),
        own: true,
      );
      await db.stickersDao.upsertStickerPackRecord(record);
      await db.conversationsDao.upsertChat('juliet@shakespeare.lit');
      final inserted = await db.messagesDao.insertMessageRow(
        MessagesCompanion(
          chatJid: const Value('juliet@shakespeare.lit'),
          sender: const Value('romeo@montague.lit'),
          stanzaId: const Value('m1'),
          body: const Value('😘'),
          timestamp: Value(DateTime.now()),
          incoming: const Value(true),
        ),
      );
      final ok = await service.hydrateMessage(
        messageId: inserted,
        meta: meta,
        sourceUrl: 'https://download.montague.lit/kiss.png',
      );
      expect(ok, isTrue);
      final row = await db.messagesDao.messageWithStanzaId(
        'juliet@shakespeare.lit',
        'm1',
      );
      expect(
        (await db.downloadsDao.path(row!.downloadKey))!,
        startsWith('cache://'),
      );
      expect(http.stored, hasLength(1));
      expect(base64.encode(http.stored.single.$1), base64.encode(bytes));

      await service.removeRecord(record);
      expect(await service.records(), isEmpty);
      expect(pubsub.retracted.single, contains('Pack12345678'));
    },
  );
}
