// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show Value;
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/matrix/messaging.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

class MatrixDelivery implements DeliveryAdapter {
  MatrixDelivery(this.session);
  final MatrixSession session;

  @override
  String get accountId => session.account.id;

  @override
  bool get ready => session.status == ConnectionStatus.connected;

  @override
  String newId() => session.client.generateUniqueTransactionId();

  @override
  Future<PreparedDelivery?> prepare(
    OutgoingJob job, {
    bool scheduling = false,
    SendConfirmation? confirm,
  }) async {
    final room = session.room(job.conversation);
    return PreparedDelivery(
      job.copyWith(
        encrypted: Value(room?.encrypted != false),
        peer: Value(scheduling ? room?.directChatMatrixID : job.peer),
      ),
    );
  }

  @override
  Future<ChatSendResult?> deliver(
    PreparedDelivery prepared, {
    required DeliveryKind kind,
    required bool Function() isClosed,
    required Future<ChatSendResult> Function(OutgoingTransport) send,
  }) async {
    if (isClosed()) return null;
    final job = prepared.job;
    final id = job.conversation;
    final token = job.token;
    final room = session.room(id);
    if (room == null ||
        room.membership != mx.Membership.join ||
        room.isSpace ||
        (kind == DeliveryKind.notice && job.peer == null) ||
        (job.peer != null && !isMatrixDirectPeer(room, job.peer!)) ||
        (job.encrypted != false && !room.encrypted) ||
        session.blocks.contains(room.directChatMatrixID)) {
      return null;
    }
    final matrix = MatrixMessaging(
      session,
      id,
      transactionId: token,
      kind: kind,
      expected: job.position == 0 ? null : job,
    );
    if (await matrix.hasLocalEcho(token)) {
      return const ChatSendResult(queued: true);
    }
    if (isClosed()) return null;
    return send(matrix);
  }
}
