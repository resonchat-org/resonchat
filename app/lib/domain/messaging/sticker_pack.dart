// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

/// Default node used by saved sticker pack URIs.
const kStickerPubsubNode = 'urn:xmpp:stickers:0';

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

/// Publisher-supplied file digest for checking cached bytes (XEP-0300).
/// A matching digest does not authenticate the publisher.
class StickerIntegrity {
  const StickerIntegrity({required this.algorithm, required this.value});

  /// `sha-1` or `sha-256`, as in the `algo` attribute.
  final String algorithm;

  /// The hash, hex or base64 as the publisher wrote it.
  final String value;

  static const String sha1 = 'sha-1';

  static const String sha256 = 'sha-256';

  /// Checks the algorithm and digest encoding before comparing file bytes.
  bool get isWellFormed {
    final shape = _shapes[algorithm.trim().toLowerCase()];
    if (shape == null) return false;
    return shape.hasMatch(value.trim());
  }

  // Accept full-length hex, base64 and base64url digests.
  static final Map<String, RegExp> _shapes = <String, RegExp>{
    sha1: RegExp(
      r'^(?:[0-9a-fA-F]{40}|[A-Za-z0-9+/]{27}=|[A-Za-z0-9_-]{27}=)$',
    ),
    sha256: RegExp(
      r'^(?:[0-9a-fA-F]{64}|[A-Za-z0-9+/]{43}=|[A-Za-z0-9_-]{43}=)$',
    ),
  };
}

/// Unverified metadata supplied by the sticker publisher.
class StickerItem {
  const StickerItem({
    required this.id,
    this.name = '',
    this.description = '',
    this.mediaType = '',
    this.size = 0,
    this.width = 0,
    this.height = 0,
    this.integrity,
    this.sources = const <String>[],
    this.suggestions = const <String>[],
    this.packId = '',
  });

  /// Opaque ID scoped to one pack.
  final String id;

  /// Optional picker label.
  final String name;

  /// Text fallback for recipients who cannot display the image.
  final String description;

  /// Declared media type. Verify against the downloaded bytes.
  final String mediaType;

  /// The declared size in bytes, or 0 when the pack did not say.
  final int size;

  /// Declared width in pixels.
  final int width;

  /// Declared height in pixels.
  final int height;

  /// Caching requires a digest of this file. The pack ID covers the entire
  /// pack and cannot verify an individual download.
  final StickerIntegrity? integrity;

  /// Untrusted XEP-0447 sources. Validate each URI before fetching it.
  final List<String> sources;

  /// `<suggest/>`: what the sender may substitute for the picture instead.
  final List<String> suggestions;

  /// PubSub item ID, empty for a standalone sticker.
  final String packId;
}

/// One sticker pack: where it lives, and what is in it.
class StickerPack {
  const StickerPack({
    required this.uri,
    required this.publisher,
    required this.node,
    required this.itemId,
    this.name = '',
    this.summary = '',
    this.restricted = false,
    this.items = const <StickerItem>[],
    this.hashAlgorithm = StickerIntegrity.sha256,
    this.hashValue = '',
  });

  /// Builds a pack from a pack URI, or null when the URI is not one.
  ///
  /// A pack URI arrives from another client and ends up pasted into a send box,
  /// so the failure here is ordinary and is a null rather than an exception.
  static StickerPack? fromUri(
    String uri, {
    String name = '',
    String summary = '',
    bool restricted = false,
    List<StickerItem> items = const <StickerItem>[],
  }) {
    final location = parsePackUri(uri);
    if (location == null) return null;
    return StickerPack(
      uri: location.uri,
      publisher: location.publisher,
      node: location.node,
      itemId: location.itemId,
      name: name,
      summary: summary,
      restricted: restricted,
      items: items,
    );
  }

  /// The pack URI — the pack's identity, and what a peer sends to share it.
  final String uri;

  /// Bare JID of the node's owner.
  final String publisher;

  /// Pubsub node holding the pack.
  final String node;

  /// Pubsub item id of the pack.
  final String itemId;

  /// `<name/>`: the pack's display name.
  final String name;

  /// `<summary/>`: the pack's description, which XEP-0449 also expects to carry
  /// copyright and licence in a form a person can read.
  final String summary;

  /// `<restricted/>`: the publisher says this pack may not be imported.
  final bool restricted;

  final List<StickerItem> items;

  /// Algorithm named by the pack's own `<hash/>` element.
  final String hashAlgorithm;

  /// Base64 value of the pack's own `<hash/>` element, or empty when unknown.
  ///
  /// The pack item id is the first 24 characters of this value (XEP-0449
  /// §4.3.2). Kept so a pack can be republished or verified without hashing an
  /// already-flattened copy of the metadata.
  final String hashValue;

  StickerPack copyWith({
    String? uri,
    String? publisher,
    String? node,
    String? itemId,
    String? name,
    String? summary,
    bool? restricted,
    List<StickerItem>? items,
    String? hashAlgorithm,
    String? hashValue,
  }) => StickerPack(
    uri: uri ?? this.uri,
    publisher: publisher ?? this.publisher,
    node: node ?? this.node,
    itemId: itemId ?? this.itemId,
    name: name ?? this.name,
    summary: summary ?? this.summary,
    restricted: restricted ?? this.restricted,
    items: items ?? this.items,
    hashAlgorithm: hashAlgorithm ?? this.hashAlgorithm,
    hashValue: hashValue ?? this.hashValue,
  );

  StickerItem? itemById(String id) {
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// Location parsed from the saved [uri].
  StickerPackUri? get location => parsePackUri(uri);
}

/// One pack's location: the node's owner, the node, and the item on it.
class StickerPackUri {
  const StickerPackUri({
    required this.publisher,
    required this.node,
    required this.itemId,
  });

  /// Bare JID of the node's owner.
  final String publisher;

  /// Pubsub node holding the pack.
  final String node;

  /// Pubsub item id of the pack.
  final String itemId;

  /// The URI, in the shape XEP-0449 §4.6 specifies: the XEP-0060 pubsub URI
  /// with `node=urn:xmpp:stickers:0`.
  ///
  /// The item id is percent-encoded, which is not decoration: the ids are
  /// base64, so a `+` left raw is read as a space by half the clients and a pack
  /// becomes unfetchable rather than merely unrecognised.
  String get uri =>
      'xmpp:$publisher?pubsub;action=retrieve;node=$node;item=${Uri.encodeComponent(itemId)}';

  @override
  String toString() => uri;
}

/// Builds a pack URI, or null when the inputs could not name one.
///
/// Lenient in the same direction as [parsePackUri]: a URI we cannot build is
/// reported as absent rather than assembled from parts that do not make a pack.
String? buildPackUri({
  required String publisher,
  required String itemId,
  String node = kStickerPubsubNode,
}) {
  final bare = publisher.trim().split('/').first;
  if (!_looksLikePublisher(bare)) return null;
  final item = itemId.trim();
  if (!_isPackItemId(item)) return null;
  final cleanedNode = node.trim();
  if (cleanedNode.isEmpty || cleanedNode.length > 512) return null;
  return StickerPackUri(publisher: bare, node: cleanedNode, itemId: item).uri;
}

/// Parses a pack URI, or null when it is not one.
///
/// Everything here comes from another client. This function is on the paste path
/// of a send box, which is the last place a person should meet a crash, so every
/// malformation is a null and the whole body is inside one catch. There is no
/// version of a malformed pack URI that is worth an exception.
///
/// The older `urn:xmpp:sticker:0:<pack-id>@<publisher>` spelling is deliberately
/// neither produced nor accepted. The two forms disagree about where the
/// publisher sits, so accepting both would mean resolving the same string to two
/// different people's packs depending on which spelling a client preferred.
StickerPackUri? parsePackUri(String raw) {
  try {
    final text = raw.trim();
    if (text.length < 6 || text.length > 2048) return null;
    if (!isStickerUriToken(text)) return null;
    if (text.substring(0, 5).toLowerCase() != 'xmpp:') return null;

    final rest = text.substring(5);
    final mark = rest.indexOf('?');
    final authority = mark < 0 ? rest : rest.substring(0, mark);
    final query = mark < 0 ? '' : rest.substring(mark + 1);

    final decodedAuthority = _percentDecode(authority);
    if (decodedAuthority == null) return null;
    // A resource is transport noise: the pack lives on the bare JID's node, and
    // keeping the resource would give one pack two URIs that do not compare
    // equal.
    final bare = decodedAuthority.split('/').first;
    if (!_looksLikePublisher(bare)) return null;

    final fields = query.split(';');
    if (fields.first.toLowerCase() != 'pubsub') return null;

    String? rawNode;
    String? rawItem;
    String? rawAction;
    for (final part in fields.skip(1)) {
      final equals = part.indexOf('=');
      if (equals <= 0) continue;
      final key = part.substring(0, equals).toLowerCase();
      final value = part.substring(equals + 1);
      switch (key) {
        case 'action':
          rawAction = value;
        case 'node':
          rawNode = value;
        case 'item':
          rawItem = value;
        // Anything else belongs to a client newer than this file. Ignoring
        // unknown keys is how we stay compatible with one.
      }
    }
    // `action=retrieve` is the only action that names a pack to display. A
    // `create` or a `retract` on the same node is a different message about a
    // different thing, and reading it as "here is a pack" would import whatever
    // the sender last retracted.
    if (rawAction != null && rawAction.toLowerCase() != 'retrieve') return null;

    final node = rawNode == null ? null : _percentDecode(rawNode);
    final item = rawItem == null ? null : _percentDecode(rawItem);
    if (node == null || node.isEmpty || node.length > 512) return null;
    if (item == null || !_isPackItemId(item)) return null;

    return StickerPackUri(publisher: bare, node: node, itemId: item);
  } catch (_) {
    // Nothing that a hand-built or hostile string does here is worth an
    // exception reaching the send box.
    return null;
  }
}

bool _looksLikePublisher(String text) {
  if (text.isEmpty || text.length > 3071) return false;
  final at = text.indexOf('@');
  if (at < 0) {
    // A node hosted by a service rather than a personal one, e.g.
    // `xmpp:pubsub.shakespeare.lit?pubsub;…`. XEP-0060 allows it and it is not
    // this file's place to refuse a pack because its owner looks unusual.
    return text.contains('.');
  }
  if (at != text.lastIndexOf('@')) return false;
  return at > 0 && at + 1 < text.length;
}

bool _isPackItemId(String id) {
  // No length to check against: XEP-0449 derives the item id from a truncated
  // hash of the pack, so a length check would reject every conforming pack.
  // What is checkable is that it is one opaque token with nothing in it that
  // could make two different URIs name the same pack, or slip a newline into a
  // log line.
  if (id.length < 8 || id.length > 256) return false;
  return isStickerUriToken(id);
}

/// A sticker URI or source token must exclude spaces, C0 controls and DEL.
bool isStickerUriToken(String text) {
  for (final unit in text.codeUnits) {
    if (unit <= 0x20 || unit == 0x7F) return false;
  }
  return true;
}

String? _percentDecode(String text) {
  try {
    return Uri.decodeComponent(text);
  } catch (_) {
    // A `%` that is not two hex digits. There is no other reading of the
    // string that means the same thing, so there is nothing to recover.
    return null;
  }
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
