// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/chat/destination.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class XmppDelivery implements DeliveryAdapter {
  XmppDelivery(this.session, this.db);
  final XmppSession session;
  final AccountDatabase db;

  @override
  String get accountId => session.account.id;

  @override
  bool get ready =>
      session.status == ConnectionStatus.connected && session.outboxReady;

  @override
  String newId() => session.xmpp.allocateStanzaId();

  @override
  Future<OutgoingJob?> prepare(
    OutgoingJob job, {
    bool scheduling = false,
    SendConfirmation? confirm,
  }) async {
    final id = job.conversation;
    final chat = await db.conversationsDao.getChat(id);
    final destination = XmppDestination(
      id,
      group: chat?.isGroup == true,
      encryptable: chat?.mucPrivateNonAnonymous == true,
    );
    final track = await destination.selectedTrack(db);
    final selected = job.pm == null ? null : decodeRecipient(id, job.pm!);
    if (job.pm != null && selected == null) throw RoomSendFailure.recipient;
    final recipient = await resolveRoomRecipient(
      db,
      id,
      group: destination.group,
      selected: selected,
      replyId: job.replyId,
    );
    if (recipient != null) {
      if (track != Track.none) throw RoomSendFailure.encryption;
      if (ready &&
          await session.xmpp.membership.privateRecipient(id, recipient.nick) !=
              recipient) {
        throw RoomSendFailure.recipient;
      }
    }
    if (scheduling &&
        !destination.plaintextRoom &&
        track == Track.none &&
        !await db.conversationsDao.plaintextAcknowledged(id)) {
      if (confirm is! ChatTrackConfirm ||
          !await confirm.confirmPlaintext(
            contact: id,
            alternative: Track.omemo,
          )) {
        return null;
      }
      await db.conversationsDao.acknowledgePlaintext(id);
    }
    return job.copyWith(
      pm: Value(
        recipient?.encode() ?? (destination.group ? publicRoomRoute : null),
      ),
      isGroup: destination.group,
      track: Value(track.stored),
    );
  }

  @override
  Future<ChatSendResult?> deliver(
    OutgoingJob job, {
    required DeliveryKind kind,
    required bool Function() isClosed,
    required SendConfirmation? confirm,
    required Future<ChatSendResult> Function(OutgoingTransport) send,
  }) async {
    final id = job.conversation;
    final token = job.token;
    final lookup = await db.messagesDao.lookupStanzaId(id, token);
    if (lookup.ambiguous) return null;
    final existing = lookup.message;
    if (existing != null && !existing.incoming) return _owned(existing, job);
    final chat = await db.conversationsDao.getChat(id);
    final track = Track.fromStored(job.track ?? '');
    if (chat == null ||
        track == null ||
        chat.isGroup != job.isGroup ||
        (kind == DeliveryKind.notice && chat.isGroup) ||
        session.xmpp.blockedJids.contains(id)) {
      return null;
    }
    if ((job.pm != null) != chat.isGroup || job.pm == '') {
      throw RoomSendFailure.recipient;
    }
    final pinned = job.pm == null ? null : decodeRecipient(id, job.pm!);
    if (chat.isGroup) {
      final resolved = await resolveRoomRecipient(
        db,
        id,
        group: true,
        selected: pinned,
        replyId: job.replyId,
      );
      if (resolved != pinned) throw RoomSendFailure.recipient;
    }
    if (pinned != null) {
      if (track != Track.none ||
          chat.mucPrivateNonAnonymous &&
              await configuredTrack(db, id) != Track.none) {
        throw RoomSendFailure.encryption;
      }
      if (await session.xmpp.membership.privateRecipient(id, pinned.nick) !=
          pinned) {
        throw RoomSendFailure.recipient;
      }
    }
    final destination = XmppDestination(
      id,
      group: chat.isGroup,
      encryptable: chat.mucPrivateNonAnonymous,
      nick: pinned?.nick,
    );
    if (!destination.allows(track) || (chat.isGroup && chat.mucNick.isEmpty)) {
      return null;
    }
    if (job.scheduledAt != null &&
        track == Track.none &&
        !destination.plaintextRoom &&
        await configuredTrack(db, id) != Track.none) {
      return null;
    }
    if (track == Track.none &&
        !destination.plaintextRoom &&
        confirm is! ChatTrackConfirm &&
        !await db.conversationsDao.plaintextAcknowledged(id)) {
      return null;
    }
    final service = session.transport(
      id,
      XmppSendOptions(
        originId: token,
        kind: kind,
        expected: job.position == 0 ? null : job,
        pinnedTrack: track,
        isGroup: chat.isGroup,
        mucEncryptable: chat.mucPrivateNonAnonymous,
        privateRecipient: pinned,
        isDisposed: isClosed,
        confirm: confirm is ChatTrackConfirm
            ? confirm
            : ChatTrackConfirm(
                confirmPlaintext: ({
                  required contact,
                  required alternative,
                }) async => false,
              ),
      ),
    );
    final result = await send(service);
    if (job.position == 0 ||
        result.sent ||
        !result.queued ||
        !await db.outboxDao.isCurrent(job)) {
      return result;
    }
    final row = await db.messagesDao.messageWithStanzaId(id, token);
    return row == null || row.incoming ? null : _owned(row, job);
  }

  // A still-pending echo or one without the retry payload must retain its job.
  ChatSendResult? _owned(Message row, OutgoingJob job) {
    const detached = ChatSendResult(queued: true);
    if (row.sendStatus == MessageSendStatus.send ||
        MessageSendStatus.isDelivered(row.sendStatus)) {
      return detached;
    }
    if (row.sendStatus != MessageSendStatus.sendFailed ||
        row.mucRoute != (job.pm ?? '')) {
      return null;
    }
    if (job.hasFile &&
        row.localPath.isEmpty &&
        (row.mediaUrl.isEmpty ||
            job.sticker != null &&
                jsonDecode(job.sticker!)['asImage'] != true)) {
      return null;
    }
    return detached;
  }
}
