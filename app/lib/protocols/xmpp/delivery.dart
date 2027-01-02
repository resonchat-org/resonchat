// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/chat/destination.dart';
import 'package:resonchat/protocols/xmpp/encryption/encrypted_send.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class _Approved extends PreparedDelivery {
  const _Approved(super.job, this.preparation);
  final SendPreparation preparation;
  @override
  bool get encrypted =>
      Track.fromStored(job.track ?? '')?.scheme.enabled == true;
}

class _KeysChanged implements SubmissionFailure {
  const _KeysChanged();
  @override
  String label(AppLocalizations l) => l.trustKeysErrorBundle;
}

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

  // A shared device lookup can outlive a cancelled send. Release the composer
  // immediately, but never let a late result open review or reach the outbox.
  Future<List<String>?> _lookupKeys(
    ChatTrackConfirm? confirm,
    Future<List<String>?> Function(ReviewTrustFn? review) lookup,
  ) async {
    final report = confirm?.onKeyLookup;
    final review = confirm?.reviewTrust;
    if (report == null || review == null) return lookup(review);
    if (confirm!.cancelled) return null;

    final cancelled = Completer<List<String>?>();
    var lookingUp = true;
    void finish() {
      if (!lookingUp) return;
      lookingUp = false;
      report(null);
    }

    report(() {
      if (lookingUp && !cancelled.isCompleted) cancelled.complete(null);
    });
    try {
      return await Future.any([
        cancelled.future,
        lookup((request) async {
          finish();
          if (cancelled.isCompleted || confirm.cancelled) return false;
          return review(request);
        }),
      ]);
    } finally {
      finish();
    }
  }

  @override
  Future<PreparedDelivery?> prepare(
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
    if (job.review &&
        (job.track != track.stored || job.isGroup != destination.group)) {
      throw const _KeysChanged();
    }
    final selected = job.pm == null ? null : decodeRecipient(id, job.pm!);
    if (job.pm != null &&
        selected == null &&
        !(job.review && job.pm == publicRoomRoute && destination.group)) {
      throw RoomSendFailure.recipient;
    }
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
    if (!destination.plaintextRoom &&
        track == Track.none &&
        !await db.conversationsDao.plaintextAcknowledged(id)) {
      if (confirm is! ChatTrackConfirm ||
          !await confirm.confirmPlaintext(
            contact: id,
            alternative: Track.omemo,
          )) {
        return null;
      }
      if (confirm.cancelled || await destination.selectedTrack(db) != track) {
        return null;
      }
      await db.conversationsDao.acknowledgePlaintext(id);
    }
    final preparation = SendPreparation(
      localOwner: ready ? null : session.account.userId,
    );
    if (track != Track.none) {
      try {
        final recipients = await _lookupKeys(
          confirm is ChatTrackConfirm ? confirm : null,
          (review) => session.xmpp.prepareEncryptedSend(
            id,
            track,
            group: destination.group,
            preparation: preparation,
            review: review,
          ),
        );
        if (recipients == null) return null;
        if (recipients.isEmpty || preparation.scope == null) {
          throw const _KeysChanged();
        }
      } on SendKeysUnavailable {
        throw const _KeysChanged();
      }
    }
    if (confirm?.cancelled == true) return null;
    return _Approved(
      job.copyWith(
        peer: Value(preparation.scope),
        pm: Value(
          recipient?.encode() ?? (destination.group ? publicRoomRoute : null),
        ),
        isGroup: destination.group,
        track: Value(track.stored),
      ),
      preparation,
    );
  }

  @override
  Future<ChatSendResult?> deliver(
    PreparedDelivery prepared, {
    required DeliveryKind kind,
    required bool Function() isClosed,
    required Future<ChatSendResult> Function(OutgoingTransport) send,
  }) async {
    final job = prepared.job;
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
    if (!destination.allows(track)) throw RoomSendFailure.encryption;
    if (chat.isGroup && chat.mucNick.isEmpty) return null;
    // A global encryption change does not clear per-chat acknowledgements.
    // Recheck the current policy even for a previously approved offline job.
    if (track == Track.none && !destination.plaintextRoom) {
      if (await configuredTrack(db, id) != Track.none) {
        if (pinned != null) throw RoomSendFailure.encryption;
        throw const _KeysChanged();
      }
      if (!await db.conversationsDao.plaintextAcknowledged(id)) {
        throw const _KeysChanged();
      }
    }
    final preparation =
        prepared is _Approved && prepared.preparation.localOwner == null
        ? prepared.preparation
        : SendPreparation(expectedScope: job.peer);
    if (track != Track.none && preparation.scope == null) {
      if (job.peer == null) throw const _KeysChanged();
      try {
        final recipients = await session.xmpp.prepareEncryptedSend(
          id,
          track,
          group: chat.isGroup,
          preparation: preparation,
        );
        if (recipients == null ||
            recipients.isEmpty ||
            preparation.scope != job.peer) {
          throw const _KeysChanged();
        }
      } on SendKeysUnavailable {
        throw const _KeysChanged();
      }
    }
    if (isClosed()) return null;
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
        preparation: preparation,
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
  Future<ChatSendResult?> _owned(Message row, OutgoingJob job) async {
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
        await db.downloadsDao.path(row.downloadKey) == null &&
        (row.mediaUrl.isEmpty ||
            job.sticker != null &&
                jsonDecode(job.sticker!)['asImage'] != true)) {
      return null;
    }
    return detached;
  }
}
