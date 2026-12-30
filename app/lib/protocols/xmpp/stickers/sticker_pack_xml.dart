// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// XEP-0449 pack XML, XEP-0447 file-sharing metadata and the pack hash.
//
// The value layer in `stickers.dart` deliberately knows nothing about XML.
// This adapter is the one place that turns between the two wire shapes:
// `<pack/>` on a pubsub node, and the `<sticker/>` + `<file-sharing/>`
// elements attached to a chat message.

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:moxxmpp/moxxmpp.dart' show XMLNode;

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';

const _urlDataNamespace = kUrlDataNamespace;

/// Converts a pure stanza shape node into moxxmpp's XML node.
XMLNode stickerStanzaNodeToXml(StickerStanzaNode node) {
  return XMLNode(
    tag: node.tag,
    attributes: <String, dynamic>{
      if (node.xmlns != null && node.xmlns!.isNotEmpty) 'xmlns': node.xmlns,
      ...node.attributes,
    },
    text: node.text,
    children: [
      for (final child in node.children) stickerStanzaNodeToXml(child),
    ],
  );
}

/// Parses a `<pack/>` pubsub payload into the pure pack value.
///
/// Returns null for anything that is not a pack element or has no readable
/// file metadata; a partially malformed item is skipped rather than taking the
/// whole pack down, which keeps one publisher's broken item from hiding the
/// rest of their pack.
StickerPack? parseStickerPackXml(
  XMLNode payload, {
  required String publisher,
  required String node,
  required String itemId,
}) {
  try {
    if (payload.tag != 'pack') return null;
    final ns = payload.xmlns;
    if (ns != null && ns.isNotEmpty && ns != kStickersNamespace) return null;

    final name = _firstText(payload, 'name');
    final summary = _firstText(payload, 'summary');
    final restricted = payload.children.any((c) => c.tag == 'restricted');

    String hashAlgorithm = StickerIntegrity.sha256;
    String hashValue = '';
    for (final hash in _hashChildren(payload)) {
      final algo = (hash.attributes['algo'] as String?)?.trim() ?? '';
      final value = hash.innerText().trim();
      if (_isKnownAlgorithm(algo) && value.isNotEmpty) {
        final normalised = algo.toLowerCase();
        if (hashValue.isEmpty ||
            normalised == StickerIntegrity.sha256 ||
            hashAlgorithm != StickerIntegrity.sha256) {
          hashAlgorithm = normalised;
          hashValue = value;
        }
      }
    }

    final items = <StickerItem>[];
    var index = 0;
    for (final itemNode in payload.findTags('item')) {
      final item = parseStickerPackItem(itemNode, index: index, packId: itemId);
      if (item != null) items.add(item);
      index++;
    }

    final uri = buildPackUri(publisher: publisher, itemId: itemId, node: node);
    if (uri == null) return null;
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
      hashAlgorithm: hashAlgorithm,
      hashValue: hashValue,
    );
  } catch (_) {
    return null;
  }
}

/// Parses one `<item>` inside a `<pack/>`.
StickerItem? parseStickerPackItem(
  XMLNode itemNode, {
  int index = 0,
  String packId = '',
}) {
  try {
    if (itemNode.tag != 'item') return null;
    final file =
        itemNode.firstTag('file', xmlns: kFileMetadataNamespace) ??
        itemNode.firstTag('file');
    if (file == null) return null;

    final mediaType = _firstText(file, 'media-type');
    final desc = _firstText(file, 'desc');
    final name = _firstText(file, 'name');
    final size = int.tryParse(_firstText(file, 'size').trim()) ?? 0;
    final width = int.tryParse(_firstText(file, 'width').trim()) ?? 0;
    final height = int.tryParse(_firstText(file, 'height').trim()) ?? 0;
    var dimWidth = width;
    var dimHeight = height;
    final dimensions = _firstText(file, 'dimensions').trim();
    if (dimensions.isNotEmpty) {
      final match = RegExp(r'^(\d+)x(\d+)$').firstMatch(dimensions);
      if (match != null) {
        dimWidth = int.parse(match.group(1)!);
        dimHeight = int.parse(match.group(2)!);
      }
    }

    StickerIntegrity? integrity;
    for (final hash in _hashChildren(file)) {
      final algo = (hash.attributes['algo'] as String?)?.trim() ?? '';
      final value = hash.innerText().trim();
      if (algo.isEmpty || value.isEmpty) continue;
      final candidate = StickerIntegrity(algorithm: algo, value: value);
      if (integrity == null || algo.toLowerCase() == StickerIntegrity.sha256) {
        integrity = candidate;
      }
    }

    final sources = <String>[];
    final sourcesNode =
        itemNode.firstTag('sources', xmlns: kSfsNamespace) ??
        itemNode.firstTag('sources');
    if (sourcesNode != null) {
      for (final child in sourcesNode.children) {
        if (child.tag != 'url-data') continue;
        final ns = child.xmlns;
        if (ns != null && ns.isNotEmpty && ns != _urlDataNamespace) continue;
        final target = (child.attributes['target'] as String?)?.trim() ?? '';
        if (target.isNotEmpty) sources.add(target);
      }
    }

    final suggestions = <String>[
      for (final suggest in itemNode.findTags('suggest'))
        if (suggest.innerText().trim().isNotEmpty) suggest.innerText().trim(),
    ];

    final attrId = (itemNode.attributes['id'] as String?)?.trim() ?? '';
    final id = attrId.isNotEmpty
        ? attrId
        : (integrity != null && integrity.value.isNotEmpty
              ? 'i$index-${integrity.value}'
              : 'i$index');

    return StickerItem(
      id: id,
      name: name,
      description: desc,
      mediaType: mediaType,
      size: size,
      width: dimWidth,
      height: dimHeight,
      integrity: integrity,
      sources: sources,
      suggestions: suggestions,
      packId: packId,
    );
  } catch (_) {
    return null;
  }
}

/// Serialises [pack] as the `<pack/>` payload published on PEP.
XMLNode stickerPackToXml(StickerPack pack) {
  return XMLNode.xmlns(
    tag: 'pack',
    xmlns: kStickersNamespace,
    children: <XMLNode>[
      if (pack.name.isNotEmpty) XMLNode(tag: 'name', text: pack.name),
      if (pack.summary.isNotEmpty) XMLNode(tag: 'summary', text: pack.summary),
      if (pack.hashValue.isNotEmpty)
        XMLNode.xmlns(
          tag: 'hash',
          xmlns: kHashesNamespace,
          attributes: <String, String>{'algo': pack.hashAlgorithm},
          text: pack.hashValue,
        ),
      if (pack.restricted) XMLNode(tag: 'restricted'),
      for (final item in pack.items) _stickerItemToXml(item),
    ],
  );
}

XMLNode _stickerItemToXml(StickerItem item) {
  final fileChildren = <XMLNode>[
    if (item.mediaType.isNotEmpty)
      XMLNode(tag: 'media-type', text: item.mediaType),
    if (item.description.isNotEmpty)
      XMLNode(tag: 'desc', text: item.description),
    if (item.name.isNotEmpty) XMLNode(tag: 'name', text: item.name),
    if (item.size > 0) XMLNode(tag: 'size', text: '${item.size}'),
    if (item.width > 0 && item.height > 0)
      XMLNode(tag: 'dimensions', text: '${item.width}x${item.height}'),
    if (item.integrity case final integrity?)
      if (integrity.value.isNotEmpty)
        XMLNode.xmlns(
          tag: 'hash',
          xmlns: kHashesNamespace,
          attributes: <String, String>{'algo': integrity.algorithm},
          text: integrity.value,
        ),
  ];
  final sourceChildren = <XMLNode>[
    for (final source in item.sources)
      XMLNode.xmlns(
        tag: 'url-data',
        xmlns: _urlDataNamespace,
        attributes: <String, String>{'target': source},
      ),
  ];
  return XMLNode(
    tag: 'item',
    children: <XMLNode>[
      XMLNode.xmlns(
        tag: 'file',
        xmlns: kFileMetadataNamespace,
        children: fileChildren,
      ),
      XMLNode.xmlns(
        tag: 'sources',
        xmlns: kSfsNamespace,
        children: sourceChildren,
      ),
      for (final suggestion in item.suggestions)
        XMLNode(tag: 'suggest', text: suggestion),
    ],
  );
}

/// One inbound sticker stanza's parsed metadata.
class ParsedInboundSticker {
  const ParsedInboundSticker({this.item, this.packUri, this.packItemId = ''});

  final StickerItem? item;
  final String? packUri;
  final String packItemId;
}

/// Parses `<sticker/>` and the sibling `<file-sharing/>` on a message stanza.
///
/// Null means the stanza has no sticker element at all. A sticker with an
/// unreadable `<file-sharing/>` still returns a non-null value with [item]
/// null so the message can fall back to its `<desc/>` body instead of
/// vanishing.
ParsedInboundSticker? parseInboundStickerStanza(XMLNode stanza) {
  try {
    final sticker = stanza.firstTag('sticker', xmlns: kStickersNamespace);
    if (sticker == null) return null;

    final rawPack = (sticker.attributes['pack'] as String?)?.trim() ?? '';
    final rawJid = (sticker.attributes['jid'] as String?)?.trim() ?? '';
    final rawNode = (sticker.attributes['node'] as String?)?.trim() ?? '';
    String? packUri;
    if (rawPack.isNotEmpty) {
      final senderBare = _bareSender(stanza);
      final publisher = rawJid.isNotEmpty ? rawJid : senderBare;
      final node = rawNode.isNotEmpty ? rawNode : kStickerPubsubNode;
      final built = buildPackUri(
        publisher: publisher,
        itemId: rawPack,
        node: node,
      );
      if (built != null) {
        final parsed = parsePackUri(built);
        packUri = parsed?.uri;
      }
    }

    StickerItem? item;
    final sharing = stanza.firstTag('file-sharing', xmlns: kSfsNamespace);
    if (sharing != null) {
      final file =
          sharing.firstTag('file', xmlns: kFileMetadataNamespace) ??
          sharing.firstTag('file');
      if (file != null) {
        final mediaType = _firstText(file, 'media-type');
        final desc = _firstText(file, 'desc');
        final name = _firstText(file, 'name');
        final size = int.tryParse(_firstText(file, 'size').trim()) ?? 0;
        var width = int.tryParse(_firstText(file, 'width').trim()) ?? 0;
        var height = int.tryParse(_firstText(file, 'height').trim()) ?? 0;
        final dimensions = _firstText(file, 'dimensions').trim();
        if (dimensions.isNotEmpty) {
          final match = RegExp(r'^(\d+)x(\d+)$').firstMatch(dimensions);
          if (match != null) {
            width = int.parse(match.group(1)!);
            height = int.parse(match.group(2)!);
          }
        }
        StickerIntegrity? integrity;
        for (final hash in _hashChildren(file)) {
          final algo = (hash.attributes['algo'] as String?)?.trim() ?? '';
          final value = hash.innerText().trim();
          if (algo.isEmpty || value.isEmpty) continue;
          final candidate = StickerIntegrity(algorithm: algo, value: value);
          if (integrity == null ||
              algo.toLowerCase() == StickerIntegrity.sha256) {
            integrity = candidate;
          }
        }
        final sources = <String>[];
        final sourcesNode =
            sharing.firstTag('sources', xmlns: kSfsNamespace) ??
            sharing.firstTag('sources');
        if (sourcesNode != null) {
          for (final child in sourcesNode.children) {
            if (child.tag != 'url-data') continue;
            final ns = child.xmlns;
            if (ns != null && ns.isNotEmpty && ns != _urlDataNamespace) {
              continue;
            }
            final target =
                (child.attributes['target'] as String?)?.trim() ?? '';
            if (target.isNotEmpty) sources.add(target);
          }
        }
        item = StickerItem(
          id: 'inbound',
          name: name,
          description: desc,
          mediaType: mediaType,
          size: size,
          width: width,
          height: height,
          integrity: integrity,
          sources: sources,
          packId: rawPack,
        );
      }
    }
    return ParsedInboundSticker(
      item: item,
      packUri: packUri,
      packItemId: rawPack,
    );
  } catch (_) {
    return const ParsedInboundSticker();
  }
}

String _bareSender(XMLNode stanza) {
  final raw =
      (stanza.attributes['from'] as String?) ??
      (stanza.attributes['to'] as String?) ??
      '';
  final bare = raw.split('/').first;
  return bare;
}

String _firstText(XMLNode node, String tag) {
  for (final child in node.children) {
    if (child.tag == tag) return child.innerText();
  }
  return '';
}

Iterable<XMLNode> _hashChildren(XMLNode node) sync* {
  for (final child in node.children) {
    if (child.tag != 'hash') continue;
    final ns = child.xmlns;
    if (ns != null && ns.isNotEmpty && ns != kHashesNamespace) continue;
    yield child;
  }
}

bool _isKnownAlgorithm(String algorithm) {
  final a = algorithm.trim().toLowerCase();
  return a == StickerIntegrity.sha1 || a == StickerIntegrity.sha256;
}

/// Full XEP-0449 pack hash and the derived pubsub item id.
class StickerPackIdentity {
  const StickerPackIdentity({
    required this.algorithm,
    required this.hashValue,
    required this.itemId,
  });

  final String algorithm;

  /// Base64 SHA-256 of the canonical pack description.
  final String hashValue;

  /// First 144 bits (24 base64 characters) of [hashValue].
  final String itemId;
}

/// Computes the XEP-0449 §4.3.2 sticker pack hash and item id.
///
/// Only the fields the spec names take part: name/summary with their language
/// tags, then each item's desc and file hashes. Everything else (sources,
/// media type, dimensions) is deliberately absent because another client
/// rewriting an upload URL must not change the pack id.
Future<StickerPackIdentity> computeStickerPackIdentity({
  required String name,
  String summary = '',
  required List<StickerItem> items,
}) async {
  final metaLines = <List<int>>[
    _metaLine('name', name),
    _metaLine('summary', summary),
  ]..sort(_compareBytes);
  final meta = <int>[for (final line in metaLines) ...line, 0x1c];

  final itemLines = <List<int>>[];
  for (final item in items) {
    final line = <int>[...utf8.encode(item.description), 0x1e];
    final hashes = <List<int>>[];
    if (item.integrity case final integrity?) {
      if (integrity.algorithm.isNotEmpty && integrity.value.isNotEmpty) {
        hashes.add(<int>[
          ...utf8.encode(integrity.algorithm.toLowerCase()),
          0x1f,
          ...utf8.encode(integrity.value),
          0x1f,
          0x1e,
        ]);
      }
    }
    hashes.sort(_compareBytes);
    for (final hash in hashes) {
      line.addAll(hash);
    }
    line.add(0x1d);
    itemLines.add(line);
  }
  itemLines.sort(_compareBytes);
  final stickers = <int>[for (final line in itemLines) ...line, 0x1c];

  final digest = await Sha256().hash(<int>[...meta, ...stickers]);
  final full = base64Encode(digest.bytes);
  return StickerPackIdentity(
    algorithm: StickerIntegrity.sha256,
    hashValue: full,
    itemId: full.substring(0, 24),
  );
}

List<int> _metaLine(String element, String content) => <int>[
  ...utf8.encode(element),
  0x1f,
  // No xml:lang on this client's pack metadata; the separator stays.
  0x1f,
  ...utf8.encode(content),
  0x1f,
  0x1e,
];

int _compareBytes(List<int> a, List<int> b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final d = a[i].compareTo(b[i]);
    if (d != 0) return d;
  }
  return a.length.compareTo(b.length);
}

/// Fills in the hash and pubsub item id of a freshly built pack.
Future<StickerPack> withComputedPackIdentity(
  StickerPack pack, {
  required String publisher,
  String node = kStickerPubsubNode,
}) async {
  final identity = await computeStickerPackIdentity(
    name: pack.name,
    summary: pack.summary,
    items: pack.items,
  );
  final uri = buildPackUri(
    publisher: publisher,
    itemId: identity.itemId,
    node: node,
  );
  if (uri == null) return pack;
  final location = parsePackUri(uri);
  if (location == null) return pack;
  return pack.copyWith(
    uri: location.uri,
    publisher: location.publisher,
    node: location.node,
    itemId: location.itemId,
    hashAlgorithm: identity.algorithm,
    hashValue: identity.hashValue,
  );
}

/// Algorithm name with the same canonical casing as [StickerIntegrity].
String canonicalIntegrityAlgorithm(String algorithm) =>
    algorithm.trim().toLowerCase();

/// Decodes a published integrity value into its raw digest bytes.
///
/// XEP-0300 uses base64, but hex and base64url are common enough that refusing
/// them would only make valid packs uncacheable. Returns null when the value
/// is not a recognised encoding for the algorithm.
Uint8List? decodeStickerIntegrityValue(StickerIntegrity integrity) {
  final algorithm = canonicalIntegrityAlgorithm(integrity.algorithm);
  final expected = switch (algorithm) {
    StickerIntegrity.sha1 => 20,
    StickerIntegrity.sha256 => 32,
    _ => 0,
  };
  if (expected == 0) return null;
  final raw = integrity.value.trim();
  try {
    if (RegExp(r'^[0-9a-fA-F]+$').hasMatch(raw) && raw.length == expected * 2) {
      return Uint8List.fromList(<int>[
        for (var i = 0; i < raw.length; i += 2)
          int.parse(raw.substring(i, i + 2), radix: 16),
      ]);
    }
    final cleaned = raw
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/');
    final unpadded = cleaned.replaceAll('=', '');
    final padded = unpadded.padRight(((unpadded.length + 3) ~/ 4) * 4, '=');
    final bytes = base64Decode(padded);
    return bytes.length == expected ? Uint8List.fromList(bytes) : null;
  } catch (_) {
    return null;
  }
}

/// Stable cache key for one sticker's bytes, or null when it has no usable
/// hash and therefore must not be cached.
String? stickerIntegrityKey(StickerItem item) {
  final integrity = item.integrity;
  if (integrity == null || !integrity.isWellFormed) return null;
  final decoded = decodeStickerIntegrityValue(integrity);
  if (decoded == null) return null;
  final algorithm = canonicalIntegrityAlgorithm(integrity.algorithm);
  return '$algorithm:${base64Url.encode(decoded)}';
}

/// Computes the base64 SHA-256 of [bytes], the form XEP-0300 uses.
Future<String> stickerSha256Base64(Uint8List bytes) async {
  final digest = await Sha256().hash(bytes);
  return base64Encode(digest.bytes);
}

/// Verifies [bytes] against a published integrity value.
Future<bool> verifyStickerIntegrity(
  StickerIntegrity integrity,
  Uint8List bytes,
) async {
  final expected = decodeStickerIntegrityValue(integrity);
  if (expected == null) return false;
  final algorithm = canonicalIntegrityAlgorithm(integrity.algorithm);
  final hash = switch (algorithm) {
    StickerIntegrity.sha1 => Sha1(),
    StickerIntegrity.sha256 => Sha256(),
    _ => null,
  };
  if (hash == null) return false;
  final digest = await hash.hash(bytes);
  if (digest.bytes.length != expected.length) return false;
  var same = true;
  for (var i = 0; i < expected.length; i++) {
    if (digest.bytes[i] != expected[i]) same = false;
  }
  return same;
}

/// Builds the marker stored on a chat row for [item].
StickerMessageMeta stickerMessageMetaForItem(
  StickerItem item, {
  String packUri = '',
}) {
  return StickerMessageMeta(
    packUri: packUri,
    algorithm: item.integrity?.algorithm ?? '',
    hashValue: item.integrity?.value ?? '',
    mediaType: item.mediaType,
    description: item.description,
    size: item.size,
    width: item.width,
    height: item.height,
  );
}

/// Minimal item for a `<sticker/>` message whose file-sharing wrapper was
/// missing or malformed: the marker still tells the UI this is a sticker and
/// the body remains its `<desc/>` fallback.
StickerItem eventStickerFallbackItem({
  String desc = '',
  String mediaType = '',
}) => StickerItem(id: 'inbound', description: desc, mediaType: mediaType);

/// Rebuilds the pure item a stored marker describes.
StickerItem stickerItemForMessageMeta(
  StickerMessageMeta meta, {
  List<String> sources = const <String>[],
}) {
  final integrity = meta.hasIntegrity
      ? StickerIntegrity(algorithm: meta.algorithm, value: meta.hashValue)
      : null;
  return StickerItem(
    id: meta.packUri.isEmpty ? 'message' : meta.packUri,
    description: meta.description,
    mediaType: meta.mediaType,
    size: meta.size,
    width: meta.width,
    height: meta.height,
    integrity: integrity,
    sources: sources,
  );
}
