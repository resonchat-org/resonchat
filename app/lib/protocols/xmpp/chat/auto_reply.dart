// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

Future<void> handleXmppAutoReply({
  required XmppSession session,
  required InboundMessage msg,
  required String chatJid,
  required bool isGroup,
  required String? ownBare,
}) async {
  if (msg.fromArchive || msg.isCarbonCopy) return;
  if (msg.encryptionError != null) return;
  if (msg.reactions != null || msg.retracts != null || msg.corrects != null) {
    return;
  }
  if (isGroup || msg.type == 'groupchat') return;
  if (msg.from.toBare().toString() == (ownBare ?? session.account.userId)) {
    return;
  }
  if (session.xmpp.blockedJids.contains(chatJid)) return;

  await session.outbox.onMessage(
    conversationId: chatJid,
    eventId: msg.stanzaId ?? msg.originId,
    body: msg.body,
  );
}
