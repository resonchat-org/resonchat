// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:moxxmpp/moxxmpp.dart' show XMLNode;
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_xml.dart';

const _packXml = '''
<pack xmlns='urn:xmpp:stickers:0'>
  <name>Marsey the Cat</name>
  <summary>Be cute or be cynical.</summary>
  <item>
    <file xmlns='urn:xmpp:file:metadata:0'>
      <media-type>image/png</media-type>
      <desc>👍</desc>
      <size>71045</size>
      <dimensions>512x512</dimensions>
      <hash xmlns='urn:xmpp:hashes:2' algo='sha-256'>0AdP8lJOWJrugSKOIAqfEKqFatIpG5JBCjjxY253ojQ=</hash>
    </file>
    <sources xmlns='urn:xmpp:sfs:0'>
      <url-data xmlns='http://jabber.org/protocol/url-data' target='https://download.montague.lit/thumbs_up.png' />
    </sources>
    <suggest>+1</suggest>
  </item>
  <item>
    <file xmlns='urn:xmpp:file:metadata:0'>
      <media-type>image/png</media-type>
      <desc>😘</desc>
      <size>67016</size>
      <dimensions>512x512</dimensions>
      <hash xmlns='urn:xmpp:hashes:2' algo='sha-256'>gw+6xdCgOcvCYSKuQNrXH33lV9NMzuDf/s0huByCDsY=</hash>
    </file>
    <sources xmlns='urn:xmpp:sfs:0'>
      <url-data xmlns='http://jabber.org/protocol/url-data' target='https://download.montague.lit/kiss.png' />
    </sources>
  </item>
  <hash xmlns='urn:xmpp:hashes:2' algo='sha-256'>EpRv28DHHzFrE4zd+xaNpVb4jbu4s74XtioExNjQzZ0=</hash>
</pack>
''';

void main() {
  group('XEP-0449 pack XML', () {
    test('parses name, summary, hash and every item', () {
      final pack = parseStickerPackXml(
        XMLNode.fromString(_packXml),
        publisher: 'romeo@montague.lit',
        node: kStickerPubsubNode,
        itemId: 'EpRv28DHHzFrE4zd+xaNpVb4',
      );
      expect(pack, isNotNull);
      expect(pack!.name, 'Marsey the Cat');
      expect(pack.summary, 'Be cute or be cynical.');
      expect(pack.publisher, 'romeo@montague.lit');
      expect(pack.hashValue, 'EpRv28DHHzFrE4zd+xaNpVb4jbu4s74XtioExNjQzZ0=');
      expect(pack.items, hasLength(2));
      final first = pack.items.first;
      expect(first.description, '👍');
      expect(first.mediaType, 'image/png');
      expect(first.size, 71045);
      expect(first.width, 512);
      expect(first.height, 512);
      expect(first.sources, ['https://download.montague.lit/thumbs_up.png']);
      expect(first.suggestions, ['+1']);
      expect(first.integrity!.algorithm, 'sha-256');
      expect(first.integrity!.isWellFormed, isTrue);
    });

    test('tolerates width and height elements used by older publishers', () {
      final pack = parseStickerPackXml(
        XMLNode.fromString('''
<pack xmlns='urn:xmpp:stickers:0'>
  <name>Legacy</name>
  <item>
    <file xmlns='urn:xmpp:file:metadata:0'>
      <media-type>image/png</media-type>
      <desc>🙂</desc>
      <width>256</width>
      <height>256</height>
    </file>
    <sources xmlns='urn:xmpp:sfs:0'>
      <url-data xmlns='http://jabber.org/protocol/url-data' target='https://example.org/a.png' />
    </sources>
  </item>
</pack>
'''),
        publisher: 'romeo@montague.lit',
        node: kStickerPubsubNode,
        itemId: 'LegacyPack123',
      );
      expect(pack!.items.single.width, 256);
      expect(pack.items.single.height, 256);
    });

    test('round trips through the publish XML', () async {
      final seed = StickerPack(
        uri: '',
        publisher: 'romeo@montague.lit',
        node: kStickerPubsubNode,
        itemId: '',
        name: 'Marsey the Cat',
        summary: 'Be cute or be cynical.',
        items: [
          StickerItem(
            id: 'one',
            description: '👍',
            mediaType: 'image/png',
            size: 3,
            width: 512,
            height: 512,
            integrity: const StickerIntegrity(
              algorithm: 'sha-256',
              value: '0AdP8lJOWJrugSKOIAqfEKqFatIpG5JBCjjxY253ojQ=',
            ),
            sources: const ['https://download.montague.lit/thumbs_up.png'],
            suggestions: const ['+1'],
          ),
        ],
      );
      final pack = await withComputedPackIdentity(
        seed,
        publisher: 'romeo@montague.lit',
      );
      expect(pack.itemId, hasLength(24));
      expect(pack.hashValue, isNotEmpty);
      expect(pack.uri, startsWith('xmpp:romeo@montague.lit?'));
      final reparsed = parseStickerPackXml(
        stickerPackToXml(pack),
        publisher: 'romeo@montague.lit',
        node: kStickerPubsubNode,
        itemId: pack.itemId,
      );
      expect(reparsed, isNotNull);
      expect(reparsed!.name, pack.name);
      expect(reparsed.hashValue, pack.hashValue);
      expect(reparsed.items.single.description, '👍');
      expect(reparsed.items.single.sources, pack.items.single.sources);
      expect(
        reparsed.items.single.integrity!.value,
        pack.items.single.integrity!.value,
      );
    });

    test('rejects a non-pack or foreign namespace payload', () {
      expect(
        parseStickerPackXml(
          XMLNode.fromString('<other xmlns="urn:xmpp:stickers:0"/>'),
          publisher: 'romeo@montague.lit',
          node: kStickerPubsubNode,
          itemId: 'EpRv28DHHzFrE4zd+xaNpVb4',
        ),
        isNull,
      );
      expect(
        parseStickerPackXml(
          XMLNode.fromString('<pack xmlns="urn:other"/>'),
          publisher: 'romeo@montague.lit',
          node: kStickerPubsubNode,
          itemId: 'EpRv28DHHzFrE4zd+xaNpVb4',
        ),
        isNull,
      );
    });
  });

  group('inbound sticker parsing', () {
    test(
      'reads marker, file-sharing metadata and without a pack attribute',
      () {
        final stanza = XMLNode.fromString('''
<message from='romeo@montague.lit/pda' to='juliet@shakespeare.lit' type='chat'>
  <body>😘</body>
  <sticker xmlns='urn:xmpp:stickers:0' />
  <file-sharing xmlns='urn:xmpp:sfs:0'>
    <file xmlns='urn:xmpp:file:metadata:0'>
      <media-type>image/png</media-type>
      <desc>😘</desc>
      <size>67016</size>
      <dimensions>512x512</dimensions>
      <hash xmlns='urn:xmpp:hashes:2' algo='sha-256'>gw+6xdCgOcvCYSKuQNrXH33lV9NMzuDf/s0huByCDsY=</hash>
    </file>
    <sources>
      <url-data xmlns='http://jabber.org/protocol/url-data' target='https://download.montague.lit/kiss.png' />
    </sources>
  </file-sharing>
</message>
''');
        final parsed = parseInboundStickerStanza(stanza);
        expect(parsed, isNotNull);
        expect(parsed!.packUri, isNull);
        final item = parsed.item!;
        expect(item.description, '😘');
        expect(item.width, 512);
        expect(item.height, 512);
        expect(item.sources, ['https://download.montague.lit/kiss.png']);
        expect(item.integrity!.algorithm, 'sha-256');
      },
    );

    test('builds the pack URI from the marker attributes', () {
      final stanza = XMLNode.fromString('''
<message from='romeo@montague.lit/pda' type='chat'>
  <sticker xmlns='urn:xmpp:stickers:0' pack='EpRv28DHHzFrE4zd+xaNpVb4' jid='pack.example' node='urn:custom:stickers' />
  <file-sharing xmlns='urn:xmpp:sfs:0'>
    <file xmlns='urn:xmpp:file:metadata:0'>
      <media-type>image/png</media-type>
      <desc>👍</desc>
      <dimensions>512x512</dimensions>
    </file>
    <sources>
      <url-data xmlns='http://jabber.org/protocol/url-data' target='https://example.org/a.png' />
    </sources>
  </file-sharing>
</message>
''');
      final parsed = parseInboundStickerStanza(stanza)!;
      expect(parsed.packUri, isNotNull);
      final uri = parsePackUri(parsed.packUri!)!;
      expect(uri.publisher, 'pack.example');
      expect(uri.node, 'urn:custom:stickers');
      expect(uri.itemId, 'EpRv28DHHzFrE4zd+xaNpVb4');
    });
  });

  group('message marker and integrity helpers', () {
    test('round trips marker fields and keeps pack URI', () {
      final meta = StickerMessageMeta(
        packUri: 'xmpp:romeo@montague.lit?pubsub;action=retrieve;node=urn:xmpp:stickers:0;item=EpRv28DHHzFrE4zd%2BxaNpVb4',
        algorithm: 'sha-256',
        hashValue: 'gw+6xdCgOcvCYSKuQNrXH33lV9NMzuDf/s0huByCDsY=',
        mediaType: 'image/png',
        description: '😘',
        size: 67016,
        width: 512,
        height: 512,
      );
      final encoded = meta.encode();
      final decoded = StickerMessageMeta.parse(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.packUri, meta.packUri);
      expect(decoded.description, '😘');
      expect(decoded.width, 512);
      expect(decoded.hasIntegrity, isTrue);
      expect(StickerMessageMeta.parse('sticker.png'), isNull);
    });

    test('canonical cache key matches hex and base64 input', () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final base64Hash = await stickerSha256Base64(bytes);
      final integrityBase64 = StickerIntegrity(
        algorithm: 'SHA-256',
        value: base64Hash,
      );
      final decoded = decodeStickerIntegrityValue(integrityBase64)!;
      final hex = decoded
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      final item = StickerItem(
        id: 'a',
        integrity: StickerIntegrity(algorithm: 'sha-256', value: hex),
      );
      final itemB64 = StickerItem(id: 'b', integrity: integrityBase64);
      expect(stickerIntegrityKey(item), stickerIntegrityKey(itemB64));
      expect(await verifyStickerIntegrity(integrityBase64, bytes), isTrue);
    });
  });
}
