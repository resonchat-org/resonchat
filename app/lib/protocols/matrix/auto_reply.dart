// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/persistence/auto_reply.dart';
import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';

bool _directPeer(mx.Room room, String sender) =>
    room.membership == mx.Membership.join &&
    !room.isSpace &&
    room.directChatMatrixID == sender &&
    (room.summary.mJoinedMemberCount ?? room.getParticipants().length) <= 2 &&
    (room.summary.mInvitedMemberCount ?? 0) == 0;

class MatrixAutoReply {
  MatrixAutoReply(this.session);
  final MatrixSession session;
  final _engine = AutoReplyEngine(loadAutoReply);
  final _pending = <(String, String)>{};

  // The first sync after startup or reconnect precedes the connected status.
  // Only the live timeline is eligible, independently of notification settings.
  bool _eligible(mx.Event event) =>
      !session.closed &&
      session.status == ConnectionStatus.connected &&
      !event.redacted &&
      event.senderId != session.account.userId &&
      !session.blocks.contains(event.senderId) &&
      _directPeer(event.room, event.senderId);

  void onTimeline(mx.Event event) {
    if (event.type != mx.EventTypes.Message &&
        event.type != mx.EventTypes.Encrypted) {
      return;
    }
    if (!_eligible(event)) return;
    if (event.type == mx.EventTypes.Encrypted) {
      _pending.add((event.room.id, event.eventId));
      if (_pending.length > 200) _pending.remove(_pending.first);
      return;
    }
    _handle(event);
  }

  // The SDK also emits late decryptions of history. Only retry events that
  // were first seen live while the account was connected.
  void onDecrypted(mx.Event event) {
    if (_pending.remove((event.room.id, event.eventId)) && _eligible(event)) {
      _handle(event);
    }
  }

  void _handle(mx.Event event) {
    if (event.type != mx.EventTypes.Message ||
        event.relationshipType == mx.RelationshipTypes.edit ||
        event.content['msgtype'] != mx.MessageTypes.Text ||
        event.text.isEmpty) {
      return;
    }
    final sender = event.senderId;
    final id = event.room.id;
    unawaited(
      _engine.handle(
        conversationId: id,
        eventId: event.eventId,
        body: matrixBody(event),
        send: (reply) async {
          if (session.closed ||
              session.status != ConnectionStatus.connected ||
              session.blocks.contains(sender)) {
            return;
          }
          final room = session.room(id);
          if (room == null || !_directPeer(room, sender)) return;
          // A notice identifies automated replies and prevents bot-to-bot loops.
          requireEncryptionIfNeeded(room);
          final thread = matrixThreadRoot(event);
          await room.sendTextEvent(
            reply,
            msgtype: mx.MessageTypes.Notice,
            parseCommands: false,
            parseMarkdown: false,
            threadRootEventId: thread == null ? null : mx.EventId(thread),
            threadLastEventId: thread == null ? null : event.eventId,
          );
        },
      ),
    );
  }
}
