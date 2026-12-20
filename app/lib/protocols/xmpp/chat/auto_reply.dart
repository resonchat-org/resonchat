// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show Value;
import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

final _log = Logger('AutoReply');

Future<void> handleXmppAutoReply({
  required AutoReplyEngine engine,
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

  await engine.handle(
    conversationId: chatJid,
    eventId: msg.stanzaId ?? msg.originId,
    body: msg.body,
    send: (reply) => _send(session, chatJid, reply),
  );
}

// Use the selected track without prompting or falling back to plaintext.
Future<void> _send(XmppSession session, String chatJid, String reply) async {
  final xmpp = session.xmpp;
  final track =
      await session.db.trackOverride(chatJid) ?? await appPrefs.globalTrack();
  if (session.status != ConnectionStatus.connected ||
      xmpp.blockedJids.contains(chatJid)) {
    return;
  }
  final stanzaId = xmpp.allocateStanzaId();
  await session.messages.insertMessage(
    MessagesCompanion(
      chatJid: Value(chatJid),
      sender: const Value('me'),
      stanzaId: Value(stanzaId),
      body: Value(reply),
      timestamp: Value(DateTime.now()),
      encMode: Value(EncModeToken.forOutgoing(track).wire),
      incoming: const Value(false),
      sendStatus: const Value(MessageSendStatus.waiting),
    ),
  );
  try {
    final outcome = await xmpp.sendOnTrack(
      JID.fromString(chatJid),
      reply,
      track: track,
      originId: stanzaId,
    );
    await session.db.updateSendStatus(
      chatJid,
      stanzaId,
      outcome.sent ? MessageSendStatus.send : MessageSendStatus.sendFailed,
    );
  } catch (e, st) {
    _log.warning('auto-reply to $chatJid failed', e, st);
    await session.db.updateSendStatus(
      chatJid,
      stanzaId,
      MessageSendStatus.sendFailed,
    );
  }
}
