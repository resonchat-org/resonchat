// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Message reactions (XEP-0444).
//
// Reactions are metadata about a message, not a message. That single fact
// drives every decision in this file:
//
//   * They go out **unencrypted**. Wrapping a reaction in OMEMO hides it from
//     every client that is not us, so the sender's other devices — and
//     Conversations, and Signal — would never see it. A reaction the other
//     person cannot see is not a reaction.
//   * They reference the target by its **origin-id** (XEP-0359), because that
//     is the id that survives archiving and replay.
//   * A broadcast is a reactor's **complete** set, not a delta. Emptying the
//     list is how someone takes a reaction back, so the receiver has to
//     replace rather than merge.

import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';

/// Reaction chips for [targetId], ready to hand to a bubble.
Future<List<ReactionGroup>> reactionsFor(
  AccountDatabase db,
  String chatJid,
  String targetId,
  String myJid,
) async {
  final rows = await db.messagesDao.reactionGroups(
    chatJid,
    targetId,
    myJid: myJid,
  );
  return rows.map(ReactionGroup.fromRow).toList();
}

/// Sends [emojis] on [targetId] to the conversation with [to].
///
/// Returns false when the stanza could not be sent, so the caller can undo its
/// optimistic chip. A reaction that silently fails is indistinguishable from one
/// the server ignored, and the sender would see their own emoji missing with no
/// way to tell the network apart from their client.
Future<bool> sendReaction(
  XmppService xmpp, {
  required JID to,
  required bool isGroup,
  required String targetId,
  required String targetEncMode,
  required List<String> emojis,
  String threadId = '',
  String threadParent = '',
}) {
  return xmpp.setReactions(
    to,
    isGroup: isGroup,
    targetId: targetId,
    targetEncMode: targetEncMode,
    emojis: emojis,
    threadId: threadId,
    threadParent: threadParent,
  );
}
