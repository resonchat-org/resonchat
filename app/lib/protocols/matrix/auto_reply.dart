// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';

class MatrixAutoReply {
  MatrixAutoReply(this.session);
  final MatrixSession session;
  final _pending = <(String, String)>{};

  // The first sync after startup or reconnect precedes the connected status.
  // Only the live timeline is eligible, independently of notification settings.
  bool _eligible(mx.Event event) =>
      !session.closed &&
      session.status == ConnectionStatus.connected &&
      !event.redacted &&
      event.senderId != session.account.userId &&
      !session.blocks.contains(event.senderId) &&
      isMatrixDirectPeer(event.room, event.senderId);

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
    final id = event.room.id;
    unawaited(
      session.outbox.onMessage(
        conversationId: id,
        eventId: event.eventId,
        body: matrixBody(event),
        directPeer: event.senderId,
        thread: matrixThreadRoot(event) ?? '',
        parent: event.eventId,
      ),
    );
  }
}
