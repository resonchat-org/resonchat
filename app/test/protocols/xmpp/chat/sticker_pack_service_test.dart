// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart' hide StickerPack;

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_pack_service.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/media/http_files.dart';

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
    String itemId,
  ) async {
    retracted.add('${host.toBare()}|$node|$itemId');
    return const Result<PubSubError, bool>(true);
  }
}

class _FakeHttpFiles extends Fake implements HttpFileService {
  final sources = <String, Uint8List>{};
  final fetched = <String>[];
  final stored = <(Uint8List, String?)>[];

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
    String? mimeOverride,
    void Function(int sent, int total)? onProgress,
  }) async => UploadedFile(
    shareUrl: 'https://upload.example/$fileName',
    mime: mimeOverride ?? 'image/png',
    fileName: fileName,
    size: clear.length,
    encrypted: encrypt,
  );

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
  late AppDatabase db;
  late _FakePubSub pubsub;
  late _FakeHttpFiles http;
  late StickerPackService service;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    pubsub = _FakePubSub();
    http = _FakeHttpFiles();
    service = StickerPackService(db, _FakeXmpp(pubsub, http));
  });

  tearDown(() => db.close());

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
    expect((await db.stickerCache(key))!.bytes, bytes);

    final second = await service.bytesForItem(item);
    expect(second, bytes);
    expect(http.fetched, hasLength(1));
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
      await db.upsertStickerPackRecord(record);
      await db.upsertChat('juliet@shakespeare.lit');
      final inserted = await db.insertMessageRow(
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
      final row = await db.messageWithStanzaId('juliet@shakespeare.lit', 'm1');
      expect(row!.localPath, startsWith('cache://'));
      expect(http.stored, hasLength(1));
      expect(base64.encode(http.stored.single.$1), base64.encode(bytes));

      await service.removeRecord(record);
      expect(await service.records(), isEmpty);
      expect(pubsub.retracted.single, contains('Pack12345678'));
    },
  );
}
