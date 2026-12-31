// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:logging/logging.dart';
import 'package:mime/mime.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_link.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/l10n/track_label.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/chat/reactions.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/control_policy.dart';
import 'package:resonchat/protocols/xmpp/encryption/encrypted_send.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/reaction_update.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_image.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_upload_name.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';
import 'package:resonchat/translate/outgoing_text.dart';
import 'package:resonchat/translate/translation_service.dart';

typedef ConfirmPlaintextFn = Future<bool> Function({
  required String contact,
  required Track alternative,
});

/// Interactive decisions are absent for unattended outbox deliveries.
class ChatTrackConfirm {
  const ChatTrackConfirm({
    required this.confirmPlaintext,
    this.retryKeys,
    this.reviewTrust,
  });

  final ConfirmPlaintextFn confirmPlaintext;
  final Future<bool> Function()? retryKeys;
  final ReviewTrustFn? reviewTrust;
}

bool _neverDisposed() => false;

class XmppSendOptions implements SendOptions {
  const XmppSendOptions({
    this.originId,
    this.pinnedTrack,
    this.autoReply = false,
    this.isGroup = false,
    this.mucEncryptable = false,
    this.privateRecipient,
    this.isDisposed = _neverDisposed,
    this.confirm,
  });
  final String? originId;
  final Track? pinnedTrack;
  final bool autoReply;
  final bool isGroup;
  final bool mucEncryptable;
  final RoomRecipient? privateRecipient;
  final bool Function() isDisposed;
  final ChatTrackConfirm? confirm;
}

extension RoomFailureLabel on RoomSendFailure {
  String label(AppLocalizations l) => switch (this) {
    RoomSendFailure.recipient => l.privateRecipientUnavailable,
    RoomSendFailure.encryption => l.privateMessageEncryptionUnavailable,
  };
}

typedef _Target = ({
  JID to,
  String type,
  Track track,
  RoomRecipient? recipient,
});

/// Sends XMPP stanzas and reconciles queued messages with local delivery state.
class XmppMessaging implements MessagingService {
  XmppMessaging(this.session, this.peerJid, this.options);
  final XmppSendOptions options;
  @override
  Duration? get typingRefresh => null;

  @override
  Future<void> type(TypingState state) async {
    if (!isGroup) {
      await _xmpp.sendChatState(JID.fromString(peerJid), state);
    }
  }

  @override
  Future<List<ReactionGroup>> reactions(String targetId) async {
    final me = _xmpp.myJid;
    return me == null ? [] : reactionsFor(session.db, peerJid, targetId, me);
  }

  final XmppSession session;
  final String peerJid;
  bool get isGroup => options.isGroup;
  bool get mucEncryptable => options.mucEncryptable;
  final _log = Logger('XmppMessaging');
  AppDatabase get _db => session.db;
  XmppService get _xmpp => session.xmpp;
  bool get _disposed => options.isDisposed();
  ReviewTrustFn? get _onTrustRequired => options.confirm?.reviewTrust;

  @override
  Future<void> markRead(ChatMessage through) async {
    final rowId = int.tryParse(through.id);
    if (rowId == null || through.conversationId != peerJid || _disposed) return;
    final marker = await _db.markChatRead(
      peerJid,
      at: through.timestamp,
      throughId: rowId,
      selectMarker:
          _xmpp.sendReadReceipts && !_xmpp.blockedJids.contains(peerJid),
    );
    if (marker == null ||
        marker.retracted ||
        marker.stanzaId.trim().isEmpty ||
        marker.sendStatus != MessageSendStatus.received ||
        _disposed ||
        !_xmpp.sendReadReceipts ||
        _xmpp.blockedJids.contains(peerJid) ||
        await _db.isBlocked(peerJid)) {
      return;
    }
    final chat = await _db.getChat(peerJid);
    if (chat == null ||
        chat.archived ||
        marker.sender.split('/').first != peerJid) {
      return;
    }
    final group = chat.isGroup;
    if (group) {
      if (!chat.mucPrivateNonAnonymous ||
          !marker.publicRoomMessage ||
          !_xmpp.membership.isPrivateNonAnonymous(peerJid) ||
          !marker.sender.startsWith('$peerJid/') ||
          marker.sender.length <= peerJid.length + 1) {
        return;
      }
    } else if (!marker.markable ||
        marker.mucRoute.isNotEmpty ||
        !(peerJid == _xmpp.myJid || await _db.trustedContact(peerJid))) {
      return;
    }
    if (_disposed) return;
    final roomId = group && marker.roomStanzaId.trim().isNotEmpty;
    final transport = await _displayedMarkerTransport(chat, marker);
    if (_disposed) return;
    await _xmpp.sendDisplayedMarker(
      JID.fromString(peerJid),
      roomId ? marker.roomStanzaId : marker.stanzaId,
      groupchat: group,
      sender: group && !roomId ? JID.fromString(marker.sender) : null,
      transport: transport,
    );
  }

  /// The protection decision for a displayed marker.
  ///
  /// PQ gets the encrypted SCE path. A protected group on legacy OMEMO or
  /// unknown policy stays suppressed (task-5's safety decision); an explicit
  /// plaintext group may still acknowledge a plaintext row in the clear.
  Future<ControlEventTransport> _displayedMarkerTransport(
    Chat chat,
    Message marker,
  ) async {
    final policy = await resolveControlEventPolicy(
      db: _db,
      chatJid: peerJid,
      globalTrack: appPrefs.globalTrack,
    );
    return displayedMarkerTransport(
      policy: policy,
      group: chat.isGroup,
      targetEncMode: marker.encMode,
    );
  }

  /// An encrypted send stays on its selected track through review and retry.
  Future<Track?> resolveTrackForSend(Track track) async {
    final confirm = options.confirm;
    if (confirm == null) return null;
    if (isGroup && !mucEncryptable) return Track.none;
    if (track != Track.none) {
      while (!_disposed) {
        try {
          final recipients = await _xmpp.prepareEncryptedSend(
            peerJid,
            track,
            group: isGroup,
            review: _onTrustRequired,
          );
          return recipients == null || _disposed ? null : track;
        } on SendKeysUnavailable {
          final retry = confirm.retryKeys;
          if (retry == null) rethrow;
          if (_disposed || !await retry()) return null;
        }
      }
      return null;
    }
    if (!await _db.plaintextAcknowledged(peerJid)) {
      if (_disposed ||
          !await confirm.confirmPlaintext(
            contact: peerJid,
            alternative: Track.omemo,
          ) ||
          _disposed) {
        return null;
      }
      await _db.acknowledgePlaintext(peerJid);
    }
    return track;
  }

  Future<void> _checkRecipient(RoomRecipient? recipient) async {
    if (recipient == null) return;
    if (_disposed ||
        !recipient.verified ||
        recipient.room != peerJid ||
        _xmpp.blockedJids.contains(peerJid) ||
        await _xmpp.membership.privateRecipient(peerJid, recipient.nick) !=
            recipient ||
        _disposed) {
      throw RoomSendFailure.recipient;
    }
  }

  Future<_Target> _target({ChatReplyTarget? reply}) async {
    final chat = await _db.getChat(peerJid);
    if (chat?.isGroup != isGroup) throw RoomSendFailure.recipient;
    final recipient = await resolveRoomRecipient(
      _db,
      peerJid,
      group: isGroup,
      selected: options.privateRecipient,
      replyId: reply?.id,
    );
    final plaintextRoom = isGroup && !mucEncryptable;
    final track =
        options.pinnedTrack ??
        (plaintextRoom
            ? Track.none
            : await _db.trackOverride(peerJid) ?? await appPrefs.globalTrack());
    // Encryption here addresses either a bare peer or all room members. Never
    // use either path for an occupant and never silently change the track.
    if ((recipient != null || plaintextRoom) && track != Track.none ||
        recipient != null && chat!.mucPrivateNonAnonymous != mucEncryptable) {
      throw RoomSendFailure.encryption;
    }
    await _checkRecipient(recipient);
    return (
      to: recipient?.address ?? JID.fromString(peerJid).toBare(),
      type: isGroup && recipient == null ? 'groupchat' : 'chat',
      track: track,
      recipient: recipient,
    );
  }

  @override
  Future<ChatSendResult> sendText(
    String body, {
    required AppLocalizations l10n,
    required void Function() onQueued,
    String? submittedDraft,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  }) async {
    final text = body.trim();
    if (text.isEmpty || _disposed) return const ChatSendResult();
    final xmpp = _xmpp;
    final peerStr = peerJid;
    final _Target target;
    try {
      target = await _target(reply: reply);
    } on RoomSendFailure catch (failure) {
      return ChatSendResult(failureReason: failure.label(l10n));
    }
    final chosen = target.track;

    // A cancelled review leaves the composer and any queued job untouched.
    if (chosen != Track.none || target.recipient != null) {
      try {
        if (await resolveTrackForSend(chosen) != chosen) {
          return const ChatSendResult();
        }
        await _checkRecipient(target.recipient);
      } on RoomSendFailure catch (failure) {
        return ChatSendResult(failureReason: failure.label(l10n));
      } on SendKeysUnavailable {
        return ChatSendResult(failureReason: l10n.trustKeysErrorBundle);
      }
    }
    final stanzaId = options.originId ?? xmpp.allocateStanzaId();
    await XmppMessageStore(_db).insertMessage(
      MessagesCompanion(
        chatJid: Value(peerStr),
        sender: const Value('me'),
        stanzaId: Value(stanzaId),
        body: Value(text),
        timestamp: Value(DateTime.now()),
        encMode: Value(EncModeToken.forOutgoing(chosen).wire),
        incoming: const Value(false),
        sendStatus: const Value(MessageSendStatus.waiting),
        replyTo: Value(reply?.id ?? ''),
        replyBody: Value(reply?.body ?? ''),
        replyAuthor: Value(reply?.author ?? ''),
        threadId: Value(threadId),
        threadParent: Value(threadParent),
      ),
      privateRecipient: target.recipient,
      submittedDraft: submittedDraft,
    );
    // The row is local, so the composer may take the next message: holding the
    // re-entrancy guard across the whole resolution is what made a second send
    // wait on the first one's round-trips.
    onQueued();

    // Plaintext keeps its existing acknowledgement and draft handoff.
    final Track? resolved;
    try {
      resolved = chosen == Track.none && target.recipient == null
          ? await resolveTrackForSend(chosen)
          : chosen;
    } catch (e, st) {
      // A lookup that throws must not strand the placeholder row on the clock.
      // The composer has already been cleared, so the visible failure belongs
      // to the bubble.
      _log.warning('resolving a track for $peerStr failed', e, st);
      return _failQueued(peerStr, stanzaId, xmpp, l10n);
    }
    if (resolved == null) {
      if (_disposed) return _failQueued(peerStr, stanzaId, xmpp, l10n);
      // Cancelled at a track dialog. The row was only ever a placeholder, so
      // drop it: a message the user chose not to send must not linger as a
      // failed bubble.
      await _db.transaction(() async {
        await _db.deleteOutgoingByStanzaId(peerStr, stanzaId);
        if (submittedDraft != null) {
          await _db.restoreUnsentDraft(peerStr, submittedDraft);
        }
      });
      return const ChatSendResult();
    }

    final SendOutcome outcome;
    try {
      final prepared = options.autoReply
          ? OutgoingText(text)
          : await translationService.prepareOutgoingText(
              _db,
              peerStr,
              text,
              l10n,
            );
      if (prepared.failure != null) {
        return await _failQueued(
          peerStr,
          stanzaId,
          xmpp,
          l10n,
          reason: prepared.failure,
        );
      }

      if (prepared.original != null) {
        await _db.transaction(() async {
          await _db.updateOutgoingBody(peerStr, stanzaId, prepared.text);
          await prepared.saveOriginal(_db, peerStr, stanzaId);
        });
      }
      await _checkRecipient(target.recipient);
      if (await _db.updateSendStatus(
            peerStr,
            stanzaId,
            MessageSendStatus.unsend,
          ) ==
          0) {
        return ChatSendResult(queued: true, failureReason: l10n.unknownReason);
      }
      outcome = await xmpp.sendOnTrack(
        target.to,
        prepared.text,
        track: chosen,
        privateRecipient: target.recipient,
        replyTo: reply == null || reply.id.isEmpty ? null : reply.id,
        quoteBody: reply?.body,
        messageType: target.type,
        originId: stanzaId,
        threadId: threadId.isEmpty ? null : threadId,
        threadParent: threadParent.isEmpty ? null : threadParent,
        onTrustRequired: _onTrustRequired,
      );
    } on RoomSendFailure catch (failure) {
      return _failQueued(
        peerStr,
        stanzaId,
        xmpp,
        l10n,
        reason: failure.label(l10n),
      );
    } catch (e, st) {
      // Sending while the socket is down can throw (or the connection can be
      // torn down between the row insert and the write). Keeping the row as
      // `waiting` would show a clock forever with nothing left to move it, so
      // record an actionable failure instead.
      _log.warning('sending to $peerStr failed', e, st);
      return _failQueued(peerStr, stanzaId, xmpp, l10n);
    }
    if (!outcome.sent) {
      final reason =
          outcome.blocked?.localizedTitle(l10n) ?? l10n.unknownReason;
      await _db.updateSendStatus(
        peerStr,
        stanzaId,
        MessageSendStatus.sendFailed,
        deliveryError: reason,
      );
      return ChatSendResult(
        queued: true,
        sent: outcome.sent,
        failureReason: reason,
      );
    }

    // Server acknowledgement (or socket write without stream management).
    await _db.updateSendStatus(peerStr, stanzaId, MessageSendStatus.send);
    return ChatSendResult(queued: true, sent: outcome.sent);
  }

  /// Marks the already-inserted placeholder as failed after an exception.
  ///
  /// The row exists, so [ChatSendResult.queued] stays true: the page must not
  /// put the text back into the composer on top of the failed bubble.
  Future<ChatSendResult> _failQueued(
    String peerStr,
    String stanzaId,
    XmppService xmpp,
    AppLocalizations l10n, {
    String? reason,
  }) async {
    final why =
        reason ??
        (xmpp.state == ConnectionStatus.connected
            ? l10n.unknownReason
            : l10n.notConnectedTryAgain);
    await _db.updateSendStatus(
      peerStr,
      stanzaId,
      MessageSendStatus.sendFailed,
      deliveryError: why,
    );
    return ChatSendResult(queued: true, failureReason: why);
  }

  /// Adds or withdraws [emoji] on the message addressed by [targetId].
  ///
  /// Withdrawing sends an *empty* set, not a set without that emoji: XEP-0444
  /// broadcasts are complete lists, so anything else leaves the withdrawn row
  /// on the sender's device forever.
  ///
  /// Optimistic in both directions, and rolled back if the send fails — a chip
  /// that appears a second late feels broken, and one that stays after a
  /// failure is a lie. Returns false when the send failed (and was rolled
  /// back).
  @override
  Future<bool> toggleReaction(String targetId, String emoji) async {
    final db = session.db;
    final xmpp = session.xmpp;
    final myJid = xmpp.myJid;
    if (myJid == null || targetId.isEmpty) return true;
    final target = await db.messageWithStanzaId(peerJid, targetId);
    final chat = await db.getChat(peerJid);
    final isGroup = chat?.isGroup == true || target?.publicRoomMessage == true;
    if (isGroup) {
      if (target?.publicRoomMessage != true) return false;
      final policy = await resolveControlEventPolicy(
        db: db,
        chatJid: peerJid,
        globalTrack: appPrefs.globalTrack,
      );
      if (groupReactionTransport(
            policy,
            targetEncMode: target?.encMode ?? '',
          ) !=
          ControlEventTransport.plaintext) {
        return false;
      }
    }
    // Captured now: the page (and with it this view model) may be gone before
    // the send returns, and the chips elsewhere should still refresh.
    void bump() => session.invalidate(SessionUpdate.reactions);

    final before = await reactionsFor(db, peerJid, targetId, myJid);
    final mine = before.where((g) => g.mine).toList();
    final next = <String>{for (final g in mine) g.emoji};
    if (next.remove(emoji)) {
      // withdrawing
    } else {
      next.add(emoji);
    }

    await session.messages.storeReaction(
      peerJid,
      ReactionUpdate(targetId: targetId, reactor: myJid, emojis: next.toList()),
    );
    bump();

    final sent = await sendReaction(
      xmpp,
      to: JID.fromString(peerJid).toBare(),
      isGroup: isGroup,
      targetId: targetId,
      targetEncMode: target?.encMode ?? '',
      emojis: next.toList(),
      threadId: target?.threadId ?? '',
      threadParent: target?.threadParent ?? '',
    );
    if (sent) return true;

    // Put the chips back exactly as they were. Re-sending the whole previous
    // set rather than just undoing this one emoji keeps the local state equal
    // to what the last successful broadcast said.
    final previous = <String>{for (final g in mine) g.emoji};
    await session.messages.storeReaction(
      peerJid,
      ReactionUpdate(
        targetId: targetId,
        reactor: myJid,
        emojis: previous.toList(),
      ),
    );
    bump();
    return false;
  }

  /// Retracts [targetId], then applies it locally.
  ///
  /// Our own messages go out as XEP-0424. In a group, a moderator retracts
  /// someone else's message with XEP-0425: an IQ to the room, addressed by
  /// the room stanza-id. The local copy is updated only after the send
  /// succeeded.
  ///
  /// [targetId] is the id we stored (origin-id).
  @override
  Future<bool> retractMessage(String targetId) async {
    final chat = await session.db.getChat(peerJid);
    final row = await session.db.messageWithStanzaId(peerJid, targetId);
    if (row == null || chat == null || row.retracted) return false;
    final recipient = row.privateRecipient;
    if (recipient != null) {
      if (!chat.isGroup || row.incoming) return false;
      try {
        await _checkRecipient(recipient);
      } on RoomSendFailure {
        return false;
      }
    } else if (chat.isGroup && !row.publicRoomMessage) {
      return false;
    }
    final group = chat.isGroup && recipient == null;
    final xmpp = session.xmpp;
    if (row.incoming) {
      if (!group || row.roomStanzaId.isEmpty) return false;
      if (!await xmpp.membership.canModerate(peerJid)) return false;
      final sent = await xmpp.moderateMessage(
        JID.fromString(peerJid).toBare(),
        stanzaId: row.roomStanzaId,
      );
      if (!sent) return false;
      final nick = chat.mucNick;
      await session.messages.markRetracted(
        peerJid,
        targetId,
        by: nick.isEmpty ? null : nick,
      );
      return true;
    }
    // A group retraction that names the origin-id does not match the message
    // other clients have. They show the notice and leave the message in place.
    if (group && row.roomStanzaId.isEmpty) return false;
    final RetractionTransport transport;
    if (recipient != null) {
      transport = RetractionTransport.plaintext;
    } else {
      final policy = await resolveControlEventPolicy(
        db: _db,
        chatJid: peerJid,
        globalTrack: appPrefs.globalTrack,
      );
      transport = retractionTransportFor(
        policy: policy,
        originalEncMode: row.encMode,
        privateMessage: false,
      );
      if (transport == RetractionTransport.blocked || _disposed) return false;
    }
    final wireId = group ? row.roomStanzaId : targetId;
    final sent = await xmpp.retractMessage(
      recipient?.address ?? JID.fromString(peerJid).toBare(),
      targetId: wireId,
      groupchat: group,
      privateRecipient: recipient,
      transport: transport,
    );
    if (!sent) return false;
    await session.messages.markRetracted(peerJid, targetId);
    return true;
  }

  /// Edits and retries must keep the original recipient and encryption track,
  /// even if the user has switched tracks or selected a different occupant.
  Future<_Target?> _originalTarget(Message row) async {
    final chat = await _db.getChat(peerJid);
    if (chat == null ||
        chat.isGroup != isGroup ||
        _xmpp.blockedJids.contains(peerJid)) {
      return null;
    }
    final requested = Track.fromStored(row.encMode.split(':').first);
    if (requested == null ||
        isGroup && !mucEncryptable && requested != Track.none) {
      return null;
    }
    final recipient = row.privateRecipient;
    if (isGroup && !row.publicRoomMessage && recipient == null) {
      throw RoomSendFailure.recipient;
    }
    if (recipient != null) {
      if (!isGroup ||
          requested != Track.none ||
          chat.mucPrivateNonAnonymous != mucEncryptable) {
        throw RoomSendFailure.encryption;
      }
      await _checkRecipient(recipient);
    }
    final track = await resolveTrackForSend(requested);
    if (track == null || track != requested || _disposed) return null;
    return (
      to: recipient?.address ?? JID.fromString(peerJid),
      type: isGroup && recipient == null ? 'groupchat' : 'chat',
      track: track,
      recipient: recipient,
    );
  }

  @override
  Future<String?> submitCorrection(
    String targetId,
    String body, {
    required AppLocalizations l10n,
  }) async {
    try {
      final row = await _db.messageWithStanzaId(peerJid, targetId);
      if (row == null ||
          row.incoming ||
          row.retracted ||
          row.mediaUrl.isNotEmpty ||
          row.localPath.isNotEmpty ||
          body.trim().isEmpty ||
          row.sendStatus == MessageSendStatus.sendFailed ||
          row.sendStatus == MessageSendStatus.waiting) {
        return l10n.unknownReason;
      }
      final target = await _originalTarget(row);
      if (target == null) return l10n.unknownReason;
      await _checkRecipient(target.recipient);
      final outcome = await _xmpp.sendOnTrack(
        target.to,
        body,
        track: target.track,
        messageType: target.type,
        privateRecipient: target.recipient,
        correctionId: targetId,
        requestReceipt: false,
        threadId: row.threadId.isEmpty ? null : row.threadId,
        threadParent: row.threadParent.isEmpty ? null : row.threadParent,
        onTrustRequired: _onTrustRequired,
      );
      if (!outcome.sent) {
        return outcome.blocked?.localizedTitle(l10n) ?? l10n.unknownReason;
      }
      await session.messages.applyCorrection(
        chatJid: peerJid,
        targetId: targetId,
        body: body,
        encMode: EncModeToken.forOutgoing(outcome.track).wire,
        privateSender: target.recipient,
      );
      return null;
    } on RoomSendFailure catch (failure) {
      return failure.label(l10n);
    } catch (_) {
      return l10n.notConnectedTryAgain;
    }
  }

  @override
  Future<bool> isUploadAvailable() => _xmpp.httpFiles.isAvailable();

  /// Uploads and sends [bytes] already chosen by the page's file picker.
  @override
  Future<ChatAttachResult> sendAttachmentBytes(
    List<int> bytes, {
    String threadId = '',
    String threadParent = '',
    required String fileName,
    required UploadProgress progress,
    required AppLocalizations l10n,
    String? mimeOverride,
  }) async {
    final xmpp = _xmpp;
    final peerStr = peerJid;

    String? placedId;
    try {
      final target = await _target();
      final fileTrack = await resolveTrackForSend(target.track);
      if (fileTrack == null || fileTrack != target.track) {
        return const ChatAttachResult();
      }
      await _checkRecipient(target.recipient);

      final data = Uint8List.fromList(bytes);
      final name = fileName.split(RegExp(r'[/\\]')).last;
      final fileLabel = name.isEmpty ? 'file' : name;
      final mime =
          mimeOverride ??
          lookupMimeType(fileName) ??
          'application/octet-stream';
      final cached = await xmpp.httpFiles.cacheLocalBytes(
        data,
        preferredName: fileLabel,
      );
      // The bubble exists before the PUT so progress can be drawn on it.
      final stanzaId = options.originId ?? xmpp.allocateStanzaId();
      await XmppMessageStore(_db).insertMessage(
        MessagesCompanion(
          chatJid: Value(peerStr),
          sender: const Value('me'),
          stanzaId: Value(stanzaId),
          body: Value(fileLabel),
          timestamp: Value(DateTime.now()),
          encMode: Value(EncModeToken.forOutgoing(fileTrack).wire),
          incoming: const Value(false),
          sendStatus: const Value(MessageSendStatus.waiting),
          mediaMime: Value(mime),
          mediaName: Value(fileLabel),
          localPath: Value(cached.path),
          threadId: Value(threadId),
          threadParent: Value(threadParent),
        ),
        privateRecipient: target.recipient,
      );
      placedId = stanzaId;
      var lastPercent = -1;
      progress(stanzaId, 0, data.length);

      final uploaded = await xmpp.httpFiles.uploadBytes(
        data,
        fileName: fileName,
        encrypt: fileTrack != Track.none,
        opaque: fileTrack == Track.pqOmemo,
        mimeOverride: mimeOverride,
        onProgress: (sent, total) {
          final percent = total <= 0 ? 0 : sent * 100 ~/ total;
          if (percent == lastPercent) return;
          lastPercent = percent;
          progress(stanzaId, sent, total);
        },
      );
      await _db.updateOutgoingFileUrl(
        peerStr,
        stanzaId,
        body: uploaded.shareUrl,
        mediaUrl: uploaded.shareUrl,
      );

      await _checkRecipient(target.recipient);
      if (await _db.updateSendStatus(
            peerStr,
            stanzaId,
            MessageSendStatus.unsend,
          ) ==
          0) {
        return ChatAttachResult(
          queued: true,
          failureReason: l10n.unknownReason,
        );
      }
      final outcome = await xmpp.sendOnTrack(
        target.to,
        uploaded.shareUrl,
        track: fileTrack,
        privateRecipient: target.recipient,
        oobUrl: uploaded.shareUrl,
        threadId: threadId.isEmpty ? null : threadId,
        threadParent: threadParent.isEmpty ? null : threadParent,
        messageType: target.type,
        originId: stanzaId,
        fileSharingNodes: fileTrack == Track.pqOmemo
            ? [
                fileSharingNode(
                  source: uploaded.shareUrl,
                  name: fileLabel,
                  mediaType: mime,
                  size: data.length,
                ),
              ]
            : const <StickerStanzaNode>[],
        onTrustRequired: _onTrustRequired,
      );
      if (!outcome.sent) {
        final reason =
            outcome.blocked?.localizedTitle(l10n) ?? l10n.unknownReason;
        await _db.updateSendStatus(
          peerStr,
          stanzaId,
          MessageSendStatus.sendFailed,
          deliveryError: reason,
        );
        return ChatAttachResult(queued: true, failureReason: reason);
      }

      await _db.updateSendStatus(peerStr, stanzaId, MessageSendStatus.send);
      return const ChatAttachResult(sent: true, queued: true);
    } on RoomSendFailure catch (failure) {
      return _attachmentFailure(placedId, failure, l10n);
    } on SendKeysUnavailable {
      return ChatAttachResult(failureReason: l10n.trustKeysErrorBundle);
    } catch (e) {
      final id = placedId;
      if (id != null) {
        await _db.updateSendStatus(
          peerStr,
          id,
          MessageSendStatus.sendFailed,
          deliveryError: '$e',
        );
      }
      return ChatAttachResult(queued: id != null, error: '$e');
    } finally {
      final id = placedId;
      if (id != null) {
        progress(id, 0, 0);
      }
    }
  }

  Future<ChatAttachResult> _attachmentFailure(
    String? id,
    RoomSendFailure failure,
    AppLocalizations l,
  ) async {
    final reason = failure.label(l);
    if (id != null) {
      await _db.updateSendStatus(
        peerJid,
        id,
        MessageSendStatus.sendFailed,
        deliveryError: reason,
      );
    }
    return ChatAttachResult(queued: id != null, failureReason: reason);
  }

  /// Reuse the original address and origin-id. Never redirect a failed room
  /// private message to the room or to the currently selected occupant.
  Future<bool> retry(
    ChatMessage message,
    AppLocalizations l, {
    String? edited,
  }) async {
    final token = message.eventId;
    final row = await _db.messageWithStanzaId(peerJid, token);
    if (row == null ||
        row.id.toString() != message.id ||
        row.incoming ||
        row.retracted ||
        row.sendStatus != MessageSendStatus.sendFailed ||
        _xmpp.blockedJids.contains(peerJid)) {
      return false;
    }
    final _Target? target;
    try {
      target = await _originalTarget(row);
    } on RoomSendFailure catch (failure) {
      await _db.updateSendStatus(
        peerJid,
        token,
        MessageSendStatus.sendFailed,
        deliveryError: failure.label(l),
      );
      return false;
    } on SendKeysUnavailable {
      return false;
    }
    if (target == null) return false;
    final (:to, :type, :track, :recipient) = target;
    final claimed = await _db.customUpdate(
      "UPDATE messages SET send_status=?, delivery_error='' WHERE id=? AND send_status=? AND retracted=0",
      variables: [
        Variable.withInt(MessageSendStatus.waiting),
        Variable.withInt(row.id),
        Variable.withInt(MessageSendStatus.sendFailed),
      ],
      updates: {_db.messages},
    );
    if (claimed != 1) return false;
    try {
      var text = edited ?? row.body;
      final file = row.localPath.isNotEmpty || row.mediaUrl.isNotEmpty;
      var fileUrl = row.mediaUrl;
      Uint8List? localBytes;
      if (file) {
        if (fileUrl.isEmpty) {
          localBytes = await mediaStore.readBytes(row.localPath);
          if (localBytes == null) throw StateError('Missing attachment');
          final upload = await _xmpp.httpFiles.uploadBytes(
            localBytes,
            fileName: row.mediaName,
            encrypt: track != Track.none,
            opaque: track == Track.pqOmemo,
            mimeOverride: row.mediaMime,
          );
          fileUrl = upload.shareUrl;
          await _db.updateOutgoingFileUrl(
            peerJid,
            token,
            body: fileUrl,
            mediaUrl: fileUrl,
          );
        }
        text = fileUrl;
        if (track == Track.pqOmemo && row.localPath.isNotEmpty) {
          localBytes = await mediaStore.readBytes(row.localPath);
        }
      } else if (edited != null) {
        await _db.updateOutgoingBody(peerJid, token, text);
      }
      StickerSendShape? retrySticker;
      final stickerMeta = StickerMessageMeta.parse(row.mediaName);
      if (stickerMeta != null && row.replyTo.isEmpty) {
        final bytes = row.localPath.isNotEmpty
            ? await mediaStore.readBytes(row.localPath)
            : null;
        if (bytes == null || fileUrl.isEmpty) {
          throw StateError('Missing sticker');
        }
        final item = stickerItemForMessageMeta(
          stickerMeta,
          sources: <String>[fileUrl],
        );
        final pack = stickerMeta.packUri.isEmpty
            ? null
            : parsePackUri(stickerMeta.packUri);
        retrySticker = stickerSendShape(
          candidate: StickerCandidate(item: item, bytes: bytes),
          pack: pack,
        );
        if (retrySticker == null) throw StateError('Sticker cannot be sent');
        text = retrySticker.cleartextBody;
      }
      final fileSharingNodes =
          file && track == Track.pqOmemo && retrySticker == null
          ? [
              fileSharingNode(
                source: fileUrl,
                name: row.mediaName,
                mediaType: row.mediaMime,
                size: localBytes?.length,
              ),
            ]
          : const <StickerStanzaNode>[];
      final replying = row.replyTo.isNotEmpty;
      await _checkRecipient(recipient);
      if (await _db.updateSendStatus(
            peerJid,
            token,
            MessageSendStatus.unsend,
          ) ==
          0) {
        return false;
      }
      final outcome = await _xmpp.sendOnTrack(
        to,
        text,
        track: track,
        privateRecipient: recipient,
        replyTo: replying ? row.replyTo : null,
        quoteBody: replying ? row.replyBody : null,
        messageType: type,
        originId: token,
        oobUrl: file ? fileUrl : null,
        threadId: row.threadId.isEmpty ? null : row.threadId,
        threadParent: row.threadParent.isEmpty ? null : row.threadParent,
        sticker: replying ? null : retrySticker,
        fileSharingNodes: fileSharingNodes,
        onTrustRequired: _onTrustRequired,
      );
      await _db.updateSendStatus(
        peerJid,
        token,
        outcome.sent ? MessageSendStatus.send : MessageSendStatus.sendFailed,
        deliveryError: outcome.sent
            ? ''
            : outcome.blocked?.localizedTitle(l) ?? l.unknownReason,
      );
      return outcome.sent;
    } catch (e) {
      await _db.updateSendStatus(
        peerJid,
        token,
        MessageSendStatus.sendFailed,
        deliveryError: e is RoomSendFailure ? e.label(l) : e.toString(),
      );
      return false;
    }
  }

  @override
  Future<ChatAttachResult> sendSticker(
    OutgoingSticker sticker, {
    String threadId = '',
    String threadParent = '',
    required AppLocalizations l10n,
    void Function()? onQueued,
  }) async {
    final xmpp = _xmpp;
    final peerStr = peerJid;
    String? placedId;
    String? cachedPath;
    try {
      final target = await _target();
      final selected = target.track;
      final track = await resolveTrackForSend(selected);
      if (track == null || track != selected) return const ChatAttachResult();
      await _checkRecipient(target.recipient);
      final pack = sticker.pack?.pack;
      final resource = await _db.outgoingStickerResource(sticker);
      final bytes = resource.image;
      final service = session.stickerPacks;
      final provisional = _provisionalStickerMetadata(sticker, pack, resource);
      if (provisional == null) {
        return ChatAttachResult(failureReason: l10n.stickerNeedsImage);
      }
      final cached = await xmpp.httpFiles.cacheLocalBytes(
        bytes,
        preferredName: stickerUploadName(resource.id, provisional.mime),
      );
      cachedPath = cached.path;
      final stanzaId = options.originId ?? xmpp.allocateStanzaId();
      await XmppMessageStore(_db).insertMessage(
        MessagesCompanion(
          chatJid: Value(peerStr),
          sender: const Value('me'),
          stanzaId: Value(stanzaId),
          body: Value(provisional.body),
          timestamp: Value(DateTime.now()),
          encMode: Value(EncModeToken.forOutgoing(selected).wire),
          incoming: const Value(false),
          sendStatus: const Value(MessageSendStatus.waiting),
          mediaUrl: Value(provisional.sourceUrl),
          mediaMime: Value(provisional.mime),
          mediaName: Value(provisional.name),
          localPath: Value(cached.path),
          threadId: Value(threadId),
          threadParent: Value(threadParent),
        ),
        privateRecipient: target.recipient,
      );
      placedId = stanzaId;
      onQueued?.call();

      StickerSendShape? shape;
      final String sourceUrl, mime, name;
      var fileSharingNodes = const <StickerStanzaNode>[];
      if (sticker.asImage) {
        mime = resource.mime;
        name = stickerUploadName(resource.id, mime);
        final kind = switch (track) {
          Track.none => StickerSendKind.plain,
          Track.omemo => StickerSendKind.omemo,
          Track.pqOmemo => StickerSendKind.pq,
        };
        final original = kind == StickerSendKind.plain
            ? pack?.items.single.sources
                  .where((url) => url.startsWith('https://'))
                  .firstOrNull
            : null;
        final url = original ?? await service.uploadResource(resource, kind);
        if (url == null) {
          await _db.deleteOutgoingByStanzaId(peerStr, stanzaId);
          await mediaStore.deletePath(cached.path);
          placedId = null;
          cachedPath = null;
          return const ChatAttachResult(uploadUnavailable: true);
        }
        sourceUrl = url;
        fileSharingNodes = [
          fileSharingNode(
            source: sourceUrl,
            name: name,
            mediaType: mime,
            size: bytes.length,
          ),
        ];
      } else {
        final StickerItem item;
        if (pack == null) {
          final prepared = await service.prepareLocalSticker(resource);
          if (prepared == null) {
            await _db.deleteOutgoingByStanzaId(peerStr, stanzaId);
            await mediaStore.deletePath(cached.path);
            placedId = null;
            cachedPath = null;
            return ChatAttachResult(failureReason: l10n.stickerNeedsImage);
          }
          item = prepared;
        } else {
          item = pack.items.single;
        }
        shape = stickerSendShape(
          candidate: StickerCandidate(item: item, bytes: bytes),
          pack: pack?.location,
        );
        if (shape == null) {
          await _db.deleteOutgoingByStanzaId(peerStr, stanzaId);
          await mediaStore.deletePath(cached.path);
          placedId = null;
          cachedPath = null;
          return ChatAttachResult(failureReason: l10n.stickerNeedsImage);
        }
        sourceUrl = item.sources.first;
        mime = sniffStickerFormat(bytes).mediaType;
        name = stickerMessageMetaForItem(
          item,
          packUri: pack?.uri ?? '',
        ).encode();
      }
      final body = shape?.cleartextBody ?? sourceUrl;
      await _db.updateOutgoingSticker(
        peerStr,
        stanzaId,
        body: body,
        mediaUrl: sourceUrl,
        mediaMime: mime,
        mediaName: name,
      );
      await _checkRecipient(target.recipient);
      if (await _db.updateSendStatus(
            peerStr,
            stanzaId,
            MessageSendStatus.unsend,
          ) ==
          0) {
        return ChatAttachResult(
          queued: true,
          failureReason: l10n.unknownReason,
        );
      }
      final outcome = await xmpp.sendOnTrack(
        target.to,
        body,
        track: track,
        privateRecipient: target.recipient,
        oobUrl: sourceUrl,
        messageType: target.type,
        originId: stanzaId,
        sticker: shape,
        fileSharingNodes: track == Track.pqOmemo ? fileSharingNodes : const [],
        threadId: threadId.isEmpty ? null : threadId,
        threadParent: threadParent.isEmpty ? null : threadParent,
        onTrustRequired: _onTrustRequired,
      );
      if (!outcome.sent) {
        final reason =
            outcome.blocked?.localizedTitle(l10n) ?? l10n.unknownReason;
        await _db.updateSendStatus(
          peerStr,
          stanzaId,
          MessageSendStatus.sendFailed,
          deliveryError: reason,
        );
        return ChatAttachResult(queued: true, failureReason: reason);
      }
      await _db.updateSendStatus(peerStr, stanzaId, MessageSendStatus.send);
      return const ChatAttachResult(sent: true, queued: true);
    } on RoomSendFailure catch (failure) {
      return _attachmentFailure(placedId, failure, l10n);
    } on SendKeysUnavailable {
      return ChatAttachResult(failureReason: l10n.trustKeysErrorBundle);
    } catch (e) {
      final id = placedId;
      if (id != null) {
        await _db.updateSendStatus(
          peerStr,
          id,
          MessageSendStatus.sendFailed,
          deliveryError: '$e',
        );
      }
      if (id == null && cachedPath != null) {
        await mediaStore.deletePath(cachedPath);
      }
      return ChatAttachResult(queued: id != null, error: '$e');
    }
  }

  ({String body, String mime, String name, String sourceUrl})?
  _provisionalStickerMetadata(
    OutgoingSticker sticker,
    StickerPack? pack,
    StickerResource resource,
  ) {
    if (sticker.asImage) {
      final mime = resource.mime;
      final name = stickerUploadName(resource.id, mime);
      return (body: name, mime: mime, name: name, sourceUrl: '');
    }

    final item = pack == null || pack.items.length != 1
        ? null
        : pack.items.single;
    if (item != null) {
      return (
        body: item.description,
        mime: sniffStickerFormat(resource.image).mediaType,
        name: stickerMessageMetaForItem(item, packUri: pack!.uri).encode(),
        sourceUrl: item.sources.firstOrNull ?? '',
      );
    }

    final info = inspectStickerImage(resource.image);
    if (info == null || !info.ready) return null;
    final preview = StickerItem(
      id: 'local-preview',
      description: '🖼',
      mediaType: info.mime,
      size: resource.image.length,
      width: info.width,
      height: info.height,
    );
    return (
      body: preview.description,
      mime: info.mime,
      name: stickerMessageMetaForItem(preview).encode(),
      sourceUrl: '',
    );
  }
}
