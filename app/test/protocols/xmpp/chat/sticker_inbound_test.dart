// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_inbound.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_mapper.dart';

void main() {
  test('a sticker stanza becomes a sticker message with media metadata', () {
    final stanza = Stanza.message(
      to: 'juliet@shakespeare.lit',
      from: 'romeo@montague.lit/pda',
      id: 'm1',
      type: 'chat',
      children: [
        XMLNode.fromString('''
<sticker xmlns='urn:xmpp:stickers:0' pack='EpRv28DHHzFrE4zd+xaNpVb4' />
'''),
        XMLNode.fromString('''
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
'''),
        MessageBodyData('😘').toXML(),
      ],
    );
    final parsed = parseInboundStickerStanza(stanza)!;
    final extensions = TypedMap<StanzaHandlerExtension>.fromList([
      InboundStickerData(parsed: parsed, packItemId: parsed.packItemId),
      const MessageBodyData('😘'),
    ]);
    final event = MessageEvent(
      JID.fromString('romeo@montague.lit/pda'),
      JID.fromString('juliet@shakespeare.lit'),
      false,
      extensions,
      id: 'm1',
      type: 'chat',
    );
    final inbound = inboundFromMessageEvent(event, roomStableIds: const {});
    expect(inbound, isNotNull);
    expect(inbound!.body, '😘');
    expect(inbound.mediaUrl, 'https://download.montague.lit/kiss.png');
    expect(inbound.mediaMime, 'image/png');
    final meta = StickerMessageMeta.parse(inbound.mediaName);
    expect(meta, isNotNull);
    expect(meta!.description, '😘');
    expect(meta.width, 512);
    expect(meta.height, 512);
    expect(meta.packUri, isNotNull);
    final packUri = parsePackUri(meta.packUri)!;
    expect(packUri.publisher, 'romeo@montague.lit');
    expect(packUri.itemId, 'EpRv28DHHzFrE4zd+xaNpVb4');
    expect(meta.integrity, isNotNull);
    expect(meta.integrity!.algorithm, 'sha-256');
    expect(messageEventHasContent(event), isTrue);
  });

  test('a sticker with no body still counts as content', () {
    final stanza = XMLNode.fromString('''
<message from='romeo@montague.lit' type='chat'>
  <sticker xmlns='urn:xmpp:stickers:0' />
</message>
''');
    final parsed = parseInboundStickerStanza(stanza)!;
    final extensions = TypedMap<StanzaHandlerExtension>.fromList([
      InboundStickerData(parsed: parsed),
    ]);
    final event = MessageEvent(
      JID.fromString('romeo@montague.lit'),
      null,
      false,
      extensions,
      id: 'm2',
      type: 'chat',
    );
    expect(messageEventHasContent(event), isTrue);
    final inbound = inboundFromMessageEvent(event, roomStableIds: const {});
    expect(inbound, isNotNull);
    expect(StickerMessageMeta.parse(inbound!.mediaName), isNotNull);
  });

  test('SFS metadata survives an encrypted attachment envelope', () {
    final anchor = List<String>.filled(44, 'ab').join();
    final url = 'aesgcm://upload.example/opaque#$anchor';
    final sfs = StatelessFileSharingData.fromXML(
      XMLNode.fromString('''
<file-sharing xmlns='urn:xmpp:sfs:0'>
  <file xmlns='urn:xmpp:file:metadata:0'>
    <name>report.pdf</name>
    <media-type>application/pdf</media-type>
    <size>42</size>
  </file>
  <sources>
    <url-data xmlns='http://jabber.org/protocol/url-data' target='$url' />
  </sources>
</file-sharing>
'''),
    );
    final event = MessageEvent(
      JID.fromString('romeo@montague.lit/pda'),
      JID.fromString('juliet@shakespeare.lit'),
      true,
      TypedMap<StanzaHandlerExtension>.fromList([
        sfs,
        const MessageBodyData('Encrypted attachment'),
      ]),
      id: 'm3',
      type: 'chat',
    );

    final inbound = inboundFromMessageEvent(event, roomStableIds: const {});
    expect(inbound, isNotNull);
    expect(inbound!.body, 'Encrypted attachment');
    expect(inbound.mediaUrl, url);
    expect(inbound.mediaMime, 'application/pdf');
    expect(inbound.mediaName, 'report.pdf');
  });
}

extension on StickerMessageMeta {
  StickerIntegrity? get integrity => hasIntegrity
      ? StickerIntegrity(algorithm: algorithm, value: hashValue)
      : null;
}
