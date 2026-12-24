// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:resonchat/protocols/xmpp/chat/stickers.dart';

/// Why a pack operation did not finish.
enum StickerPackFailure {
  invalidUri,
  notConnected,
  unsupported,
  notFound,
  invalidPack,
  protectedPack,
  emptyPack,
  uploadUnavailable,
  noSafeStickers,
  publishFailed,
  network,
}

/// One locally remembered XEP-0449 sticker pack.
///
/// [pack] is the copy this account uses for sending: our own PEP item for a
/// pack we published or imported (XEP-0449 §4.5), or the original source when
/// publishing a copy failed. [sourceUri] keeps where an imported pack came
/// from even after it was duplicated to our PEP node.
class StickerPackRecord {
  const StickerPackRecord({
    required this.pack,
    this.imported = false,
    this.own = false,
    this.sourceUri = '',
  });

  final StickerPack pack;

  /// Came from somebody else's node (even when duplicated to ours).
  final bool imported;

  /// Published by this account and safe to retract from our PEP node.
  final bool own;

  /// Original `xmpp:` pack URI when [imported]; empty for a local pack.
  final String sourceUri;

  String get uri => pack.uri;

  StickerPackRecord copyWith({
    StickerPack? pack,
    bool? imported,
    bool? own,
    String? sourceUri,
  }) => StickerPackRecord(
    pack: pack ?? this.pack,
    imported: imported ?? this.imported,
    own: own ?? this.own,
    sourceUri: sourceUri ?? this.sourceUri,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'pack': <String, Object?>{
      'uri': pack.uri,
      'publisher': pack.publisher,
      'node': pack.node,
      'itemId': pack.itemId,
      'name': pack.name,
      'summary': pack.summary,
      'restricted': pack.restricted,
      'hashAlgorithm': pack.hashAlgorithm,
      'hashValue': pack.hashValue,
      'items': [
        for (final item in pack.items)
          <String, Object?>{
            'id': item.id,
            'name': item.name,
            'description': item.description,
            'mediaType': item.mediaType,
            'size': item.size,
            'width': item.width,
            'height': item.height,
            if (item.integrity != null) ...<String, Object?>{
              'integrityAlgorithm': item.integrity!.algorithm,
              'integrityValue': item.integrity!.value,
            },
            'sources': item.sources,
            'suggestions': item.suggestions,
            'packId': item.packId,
          },
      ],
    },
    'imported': imported,
    'own': own,
    'sourceUri': sourceUri,
  };

  static StickerPackRecord? fromJson(Object? raw) {
    try {
      if (raw is! Map) return null;
      final packRaw = raw['pack'];
      if (packRaw is! Map) return null;
      final itemsRaw = packRaw['items'];
      final items = <StickerItem>[];
      if (itemsRaw is List) {
        for (final entry in itemsRaw) {
          if (entry is! Map) continue;
          final algo = entry['integrityAlgorithm'];
          final value = entry['integrityValue'];
          final integrity = algo is String && algo.isNotEmpty && value is String
              ? StickerIntegrity(algorithm: algo, value: value)
              : null;
          int asInt(Object? v) =>
              v is int ? v : (v is num ? v.toInt() : int.tryParse('$v') ?? 0);
          List<String> asList(Object? v) => v is List
              ? [
                  for (final x in v)
                    if (x is String) x,
                ]
              : const [];
          items.add(
            StickerItem(
              id: '${entry['id'] ?? ''}',
              name: '${entry['name'] ?? ''}',
              description: '${entry['description'] ?? ''}',
              mediaType: '${entry['mediaType'] ?? ''}',
              size: asInt(entry['size']),
              width: asInt(entry['width']),
              height: asInt(entry['height']),
              integrity: integrity,
              sources: asList(entry['sources']),
              suggestions: asList(entry['suggestions']),
              packId: '${entry['packId'] ?? ''}',
            ),
          );
        }
      }
      final publisher = '${packRaw['publisher'] ?? ''}';
      final node = '${packRaw['node'] ?? kStickerPubsubNode}';
      final itemId = '${packRaw['itemId'] ?? ''}';
      final parsedUri =
          parsePackUri('${packRaw['uri'] ?? ''}') ??
          (publisher.isNotEmpty && itemId.isNotEmpty
              ? parsePackUri(
                  buildPackUri(
                        publisher: publisher,
                        itemId: itemId,
                        node: node,
                      ) ??
                      '',
                )
              : null);
      if (parsedUri == null) return null;
      final pack = StickerPack(
        uri: parsedUri.uri,
        publisher: parsedUri.publisher,
        node: parsedUri.node,
        itemId: parsedUri.itemId,
        name: '${packRaw['name'] ?? ''}',
        summary: '${packRaw['summary'] ?? ''}',
        restricted: packRaw['restricted'] == true,
        items: items,
        hashAlgorithm: '${packRaw['hashAlgorithm'] ?? StickerIntegrity.sha256}',
        hashValue: '${packRaw['hashValue'] ?? ''}',
      );
      return StickerPackRecord(
        pack: pack,
        imported: raw['imported'] == true,
        own: raw['own'] == true,
        sourceUri: '${raw['sourceUri'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }

  static List<StickerPackRecord> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const <StickerPackRecord>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <StickerPackRecord>[];
      return <StickerPackRecord>[for (final entry in decoded) ?fromJson(entry)];
    } catch (_) {
      return const <StickerPackRecord>[];
    }
  }

  static String encodeList(List<StickerPackRecord> records) =>
      jsonEncode([for (final record in records) record.toJson()]);
}
