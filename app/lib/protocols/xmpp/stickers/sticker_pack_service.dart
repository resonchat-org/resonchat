// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// XEP-0449 sticker packs: PEP fetch/publish/retract, source fetching with
// integrity + decoder checks, and the local installed-pack list.

import 'dart:async';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart' hide StickerPack;

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_link.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_image.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_upload_name.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';

final _log = Logger('StickerPackService');

class StickerPackImportResult {
  const StickerPackImportResult({
    this.record,
    this.failure,
    this.publishedCopy = false,
  });

  final StickerPackRecord? record;
  final StickerPackFailure? failure;

  /// True when the pack was also copied to this account's PEP node.
  final bool publishedCopy;

  bool get ok => record != null && failure == null;
}

class StickerPackPublishResult {
  const StickerPackPublishResult({this.record, this.failure});

  final StickerPackRecord? record;
  final StickerPackFailure? failure;

  bool get ok => record != null && failure == null;
}

/// Fetches and caches sticker bytes, and keeps installed pack records.
class StickerPackService {
  StickerPackService(this.db, this.xmpp);

  final AccountDatabase db;
  final XmppService xmpp;

  // Share network work only. Each manifest has its own display constraints.
  final _inflight = <(String, int), Future<Uint8List>>{};

  Future<Uint8List> _fetch(String source, int limit) {
    final key = (source, limit);
    return _inflight.putIfAbsent(
      key,
      () => xmpp.httpFiles.fetchBytes(source, maxBytes: limit).whenComplete(() {
        _inflight.remove(key);
      }),
    );
  }

  Stream<List<StickerPackRecord>> watchRecords() =>
      db.stickersDao.watchStickerPackRecords();

  Future<List<StickerPackRecord>> records() =>
      db.stickersDao.stickerPackRecords();

  /// Imports a pack named by its `xmpp:` pubsub URI.
  ///
  /// A non-restricted pack from another owner is duplicated to this account's
  /// PEP node preserving the pack id (XEP-0449 §4.5). If that publish fails
  /// the pack is still usable from the original source, because a working
  /// pack is worth more than a failed copy.
  Future<StickerPackImportResult> importFromUri(String rawUri) async {
    final location = parsePackUri(rawUri);
    if (location == null) {
      return const StickerPackImportResult(
        failure: StickerPackFailure.invalidUri,
      );
    }
    final pubsub = xmpp.pubsub;
    if (pubsub == null) {
      return const StickerPackImportResult(
        failure: StickerPackFailure.notConnected,
      );
    }
    PubSubItem? item;
    try {
      final result = await pubsub
          .getItem(
            JID.fromString(location.publisher),
            location.node,
            location.itemId,
          )
          .timeout(const Duration(seconds: 15));
      if (!result.isType<PubSubItem>()) {
        return const StickerPackImportResult(
          failure: StickerPackFailure.notFound,
        );
      }
      item = result.get<PubSubItem>();
    } catch (e) {
      _log.warning('fetching sticker pack $rawUri failed: $e');
      return const StickerPackImportResult(failure: StickerPackFailure.network);
    }

    final sourcePack = parseStickerPackXml(
      item.payload,
      publisher: location.publisher,
      node: location.node,
      itemId: location.itemId,
    );
    if (sourcePack == null) {
      return const StickerPackImportResult(
        failure: StickerPackFailure.invalidPack,
      );
    }
    if (sourcePack.restricted) {
      return const StickerPackImportResult(
        failure: StickerPackFailure.protectedPack,
      );
    }
    if (sourcePack.items.isEmpty) {
      return const StickerPackImportResult(
        failure: StickerPackFailure.emptyPack,
      );
    }

    final ownJid = xmpp.myJid;
    final sameOwner =
        ownJid != null &&
        ownJid.toLowerCase() == sourcePack.publisher.toLowerCase() &&
        sourcePack.node == kStickerPubsubNode;

    var stored = sourcePack;
    var own = sameOwner;
    var publishedCopy = sameOwner;
    if (!sameOwner && ownJid != null) {
      final fullHash = sourcePack.hashValue.isNotEmpty
          ? sourcePack.hashValue
          : (await computeStickerPackIdentity(
              name: sourcePack.name,
              summary: sourcePack.summary,
              items: sourcePack.items,
            )).hashValue;
      final ownUri = buildPackUri(
        publisher: ownJid,
        itemId: sourcePack.itemId,
        node: kStickerPubsubNode,
      );
      if (ownUri != null) {
        final copy = sourcePack.copyWith(
          uri: ownUri,
          publisher: ownJid,
          node: kStickerPubsubNode,
          hashAlgorithm: StickerIntegrity.sha256,
          hashValue: fullHash,
        );
        if (await _publishPack(copy)) {
          stored = copy;
          own = true;
          publishedCopy = true;
        }
      }
    }

    final record = StickerPackRecord(
      pack: stored,
      imported: !sameOwner,
      own: own,
      sourceUri: location.uri,
    );
    await db.stickersDao.upsertStickerPackRecord(record);
    return StickerPackImportResult(
      record: record,
      publishedCopy: publishedCopy,
    );
  }

  Future<String?> uploadResource(
    StickerResource resource,
    StickerSendKind kind, {
    bool asImage = true,
  }) async {
    final bytes = resource.image;
    final mime = resource.mime;
    final cached = await db.stickersDao.stickerLink(
      id: resource.id,
      kind: kind,
      asImage: asImage,
    );
    if (cached != null) return cached.url;
    if (!await xmpp.httpFiles.isAvailable()) return null;
    final upload = await xmpp.httpFiles.uploadBytes(
      bytes,
      fileName: stickerUploadName(resource.id, mime),
      encrypt: kind != StickerSendKind.plain,
      opaque: kind != StickerSendKind.plain,
      mimeOverride: mime,
    );
    final now = DateTime.now();
    final url = upload.shareUrl;
    if (!stickerLinkUsable(url: url, uploadedAt: now, kind: kind, now: now)) {
      return null;
    }
    await db.stickersDao.rememberStickerLink(
      id: resource.id,
      kind: kind,
      asImage: asImage,
      url: url,
      uploadedAt: now,
    );
    return url;
  }

  Future<StickerItem?> prepareLocalSticker(StickerResource resource) async {
    final image = inspectStickerImage(resource.image);
    if (image == null || !image.ready) return null;
    final url = await uploadResource(
      resource,
      StickerSendKind.plain,
      asImage: false,
    );
    if (url == null) throw StateError('Sticker upload unavailable');
    final item = StickerItem(
      id: 'saved-${resource.id}',
      description: '🖼',
      mediaType: image.mime,
      size: resource.image.length,
      width: image.width,
      height: image.height,
      integrity: StickerIntegrity(
        algorithm: StickerIntegrity.sha256,
        value: await stickerSha256Base64(resource.image),
      ),
      sources: [url],
    );
    return item;
  }

  /// Builds a pack from the confirmed members of one local pack, uploads the
  /// files, publishes to PEP, and remembers the resulting pack.
  Future<StickerPackPublishResult> publishStickerAlbum({
    required int albumId,
    required String name,
    required Set<int> resourceIds,
    String summary = '',
  }) async {
    final ownJid = xmpp.myJid;
    final pubsub = xmpp.pubsub;
    if (ownJid == null || pubsub == null) {
      return const StickerPackPublishResult(
        failure: StickerPackFailure.notConnected,
      );
    }
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      return const StickerPackPublishResult(
        failure: StickerPackFailure.invalidPack,
      );
    }
    final saved = await db.stickersDao.confirmedAlbumStickers(
      albumId,
      resourceIds,
    );
    final items = <StickerItem>[];
    for (final row in saved) {
      try {
        final prepared = await prepareLocalSticker(row);
        if (prepared == null) continue;
        final candidate = StickerCandidate(item: prepared, bytes: row.image);
        if (isSafeToSend(candidate)) items.add(prepared);
      } catch (e) {
        _log.warning('upload for sticker ${row.id} failed: $e');
        return const StickerPackPublishResult(
          failure: StickerPackFailure.uploadUnavailable,
        );
      }
    }
    if (items.isEmpty) {
      return const StickerPackPublishResult(
        failure: StickerPackFailure.noSafeStickers,
      );
    }
    final seedPack = StickerPack(
      uri: '',
      publisher: ownJid,
      node: kStickerPubsubNode,
      itemId: '',
      name: trimmedName,
      summary: summary.trim(),
      items: items,
    );
    final pack = await withComputedPackIdentity(seedPack, publisher: ownJid);
    if (pack.itemId.isEmpty || !await _publishPack(pack)) {
      return const StickerPackPublishResult(
        failure: StickerPackFailure.publishFailed,
      );
    }
    final record = StickerPackRecord(pack: pack, own: true);
    await db.stickersDao.upsertStickerPackRecord(record);
    return StickerPackPublishResult(record: record);
  }

  Future<bool> _publishPack(StickerPack pack) async {
    final pubsub = xmpp.pubsub;
    final ownJid = xmpp.myJid;
    if (pubsub == null || ownJid == null) return false;
    try {
      final result = await pubsub
          .publish(
            JID.fromString(ownJid),
            kStickerPubsubNode,
            stickerPackToXml(pack),
            id: pack.itemId,
            options: const PubSubPublishOptions(
              accessModel: 'open',
              maxItems: 'max',
            ),
          )
          .timeout(const Duration(seconds: 15));
      return result.isType<bool>() && result.get<bool>();
    } catch (e) {
      _log.warning('publishing sticker pack ${pack.itemId} failed: $e');
      return false;
    }
  }

  /// Removes a pack from the local list and retracts our PEP copy when we
  /// published it.
  Future<void> removeRecord(StickerPackRecord record) async {
    final ownJid = xmpp.myJid;
    final pubsub = xmpp.pubsub;
    if (record.own && ownJid != null && pubsub != null) {
      try {
        await pubsub
            .retract(
              JID.fromString(ownJid),
              kStickerPubsubNode,
              record.pack.itemId,
            )
            .timeout(const Duration(seconds: 8));
      } catch (e) {
        _log.fine('retracting sticker pack ${record.pack.itemId}: $e');
      }
    }
    for (final item in record.pack.items) {
      final key = stickerIntegrityKey(item);
      if (key != null) await db.stickersDao.deleteStickerCache(key);
    }
    await db.stickersDao.deleteStickerPackRecord(record.uri);
  }

  /// Returns verified bytes for [item], downloading and caching them once.
  Future<Uint8List?> bytesForItem(StickerItem item, {int? maxBytes}) async {
    final limit = maxBytes == null || maxBytes > kStickerCacheMaxBytes
        ? kStickerCacheMaxBytes
        : maxBytes;
    if (limit <= 0 || item.size > limit) return null;
    Uint8List? displayable(Uint8List bytes) =>
        bytes.length <= limit &&
            isSafeToDisplay(StickerCandidate(item: item, bytes: bytes))
        ? bytes
        : null;

    final sources = <String>[
      for (final source in item.sources)
        if (_isHttpSource(source)) source.trim(),
    ];
    if (sources.isEmpty) return null;
    final cacheKey = stickerIntegrityKey(item);
    if (cacheKey != null) {
      // A locally saved original can satisfy a pack before any network fetch.
      if (item.integrity case final integrity?
          when canonicalIntegrityAlgorithm(integrity.algorithm) ==
              StickerIntegrity.sha256) {
        final digest = decodeStickerIntegrityValue(integrity);
        if (digest != null) {
          final resource = await db.stickersDao.stickerByHash(
            stickerHashHex(digest),
          );
          if (resource != null) return displayable(resource.image);
        }
      }
      final cached = await db.stickersDao.stickerCache(cacheKey);
      if (cached != null) {
        if (await verifyStickerIntegrity(item.integrity!, cached.bytes)) {
          return displayable(cached.bytes);
        }
        await db.stickersDao.deleteStickerCache(cacheKey);
      }
    }
    for (final source in sources) {
      Uint8List bytes;
      try {
        bytes = await _fetch(source, limit);
      } catch (e) {
        _log.fine('fetching sticker source $source failed: $e');
        continue;
      }
      if (bytes.isEmpty || bytes.length > limit) continue;
      if (item.integrity case final integrity? when integrity.isWellFormed) {
        final verified = await verifyStickerIntegrity(integrity, bytes);
        if (!verified) {
          _log.warning(
            'sticker bytes from $source do not match the published hash',
          );
          continue;
        }
      }
      final candidate = StickerCandidate(item: item, bytes: bytes);
      final verdict = StickerSafety.check(candidate);
      if (!verdict.canDisplay) {
        _log.warning(
          'sticker refused for display: ${verdict.blockedDisplay?.name}',
        );
        continue;
      }
      if (cacheKey != null && verdict.canCache) {
        await db.stickersDao.putStickerCache(
          key: cacheKey,
          bytes: bytes,
          mime: sniffStickerFormat(bytes).mediaType,
        );
      }
      return bytes;
    }
    return null;
  }

  /// Downloads and stores the file for a received sticker message so the
  /// bubble can draw it and "save to stickers" works.
  Future<bool> hydrateMessage({
    required int messageId,
    required StickerMessageMeta meta,
    required String sourceUrl,
    int? maxBytes,
  }) async {
    final item = stickerItemForMessageMeta(meta, sources: [sourceUrl]);
    final bytes = await bytesForItem(item, maxBytes: maxBytes);
    if (bytes == null || bytes.isEmpty) return false;
    final mime = meta.mediaType.isNotEmpty
        ? meta.mediaType
        : sniffStickerFormat(bytes).mediaType;
    final extension = switch (mime.toLowerCase()) {
      'image/jpeg' || 'image/jpg' => 'jpg',
      'image/webp' => 'webp',
      _ => 'png',
    };
    final cached = await xmpp.httpFiles.cacheLocalBytes(
      bytes,
      preferredName: 'sticker-$messageId.$extension',
    );
    return await XmppMessageStore(db).attachDownload(messageId, cached.path) !=
        null;
  }

  static bool _isHttpSource(String raw) {
    final text = raw.trim();
    final lower = text.toLowerCase();
    return lower.startsWith('https://') || lower.startsWith('http://');
  }
}
