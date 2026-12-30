// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Inbound and outbound XEP-0449 `<sticker/>` + `<file-sharing/>` stanza
// integration. Parsing and safety live in the pure value layer; this file is
// only the moxxmpp manager and extensions that carry the parsed shape through
// a message pipeline.

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';

const stickerInboundManagerId = 'resonchat-sticker-inbound';

/// Parsed sticker payload found on an inbound message.
class InboundStickerData implements StanzaHandlerExtension {
  const InboundStickerData({required this.parsed, this.packItemId = ''});

  final ParsedInboundSticker parsed;
  final String packItemId;
}

/// Outbound extension letting MessageManager emit sticker elements for a
/// message that is encrypted by the classic OMEMO track.
class OutboundStickerData implements StanzaHandlerExtension {
  const OutboundStickerData(this.children);

  final List<XMLNode> children;
}

List<XMLNode> stickerSendingCallback(
  TypedMap<StanzaHandlerExtension> extensions,
) => extensions.get<OutboundStickerData>()?.children ?? const <XMLNode>[];

/// Recognizes the `<sticker xmlns='urn:xmpp:stickers:0'/>` marker on incoming
/// messages and parses its accompanying XEP-0447 file-sharing element.
class StickerInboundManager extends XmppManagerBase {
  StickerInboundManager() : super(stickerInboundManagerId);

  @override
  Future<bool> isSupported() async => true;

  @override
  List<StanzaHandler> getIncomingStanzaHandlers() => [
    StanzaHandler(
      stanzaTag: 'message',
      tagName: 'sticker',
      tagXmlns: kStickersNamespace,
      priority: messageExtensionPriority,
      callback: _onMessage,
    ),
  ];

  Future<StanzaHandlerData> _onMessage(
    Stanza stanza,
    StanzaHandlerData state,
  ) async {
    final parsed = parseInboundStickerStanza(stanza);
    if (parsed == null) return state;
    return state
      ..extensions.set(
        InboundStickerData(parsed: parsed, packItemId: parsed.packItemId),
      );
  }
}
