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
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/l10n/track_label.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/chat/reactions.dart';
import 'package:resonchat/protocols/xmpp/chat/replies.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_link.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_image.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/inbound/reaction_update.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/translate/outgoing_text.dart';
import 'package:resonchat/translate/translation_service.dart';

typedef ConfirmPlaintextFn = Future<bool> Function({
  required String contact,
  required Track alternative,
});

/// Asks the user which track to use instead of one that cannot be used.
/// Implemented by the page with `askTrackSubstitute` from track_dialogs.dart.
typedef AskTrackSubstituteFn = Future<Track?> Function({
  required TrackBlocked blocked,
  required Track alternative,
});

/// The user-facing questions [ChatViewModel.resolveTrackForSend] may need
/// answered. The page implements them (and must answer "no" once it is gone).
class ChatTrackConfirm {
  const ChatTrackConfirm({
    required this.confirmPlaintext,
    required this.askTrackSubstitute,
  });

  final ConfirmPlaintextFn confirmPlaintext;
  final AskTrackSubstituteFn askTrackSubstitute;
}

bool _neverDisposed() => false;

class XmppSendOptions implements SendOptions {
  const XmppSendOptions({
    this.originId,
    this.pinnedTrack,
    this.autoReply = false,
    this.isGroup = false,
    this.mucEncryptable = false,
    this.mucPmNick,
    this.isDisposed = _neverDisposed,
    this.confirm,
  });
  final String? originId;
  final Track? pinnedTrack;
  final bool autoReply;
  final bool isGroup;
  final bool mucEncryptable;
  final String? mucPmNick;
  final bool Function() isDisposed;
  final ChatTrackConfirm? confirm;
}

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

  @override
  Future<void> markRead(ChatMessage through) async {
    final rowId = int.parse(through.id);
    await _db.markChatRead(peerJid, at: through.timestamp, throughId: rowId);
    if (!_xmpp.sendReadReceipts || _xmpp.blockedJids.contains(peerJid)) return;
    final chat = await _db.getChat(peerJid);
    if (chat == null || (chat.isGroup && !chat.mucPrivateNonAnonymous)) return;
    final marker = await _db.displayedMarker(
      peerJid,
      group: chat.isGroup,
      at: through.timestamp,
      throughId: rowId,
    );
    if (marker == null) return;
    await _xmpp.sendDisplayedMarker(
      JID.fromString(peerJid),
      marker,
      groupchat: chat.isGroup,
    );
  }

  /// Track resolution / plaintext confirm — shared by 1:1 and MUC.
  ///
  /// When the chosen track cannot be used, asks via [confirm] (e.g. PQ
  /// unavailable → offer standard), never silently downgrades. Returns null
  /// when the user declined or the view model is gone.
  Future<Track?> resolveTrackForSend(Track track) async {
    var chosen = track;
    final xmpp = _xmpp;
    final peerStr = peerJid;
    final peer = JID.fromString(peerStr).toBare();

    final confirm = options.confirm;
    if (confirm == null) return null;
    if (isGroup && !mucEncryptable) chosen = Track.none;
    final TrackResolution resolution;
    if (chosen == Track.none) {
      // Plaintext never needs a device list, including private room messages.
      resolution = const TrackResolution(track: Track.none, blocked: null);
    } else if (isGroup) {
      resolution = await xmpp.resolveGroupchatTrack(
        roomJid: peer.toString(),
        requested: chosen,
      );
    } else {
      final caps = await xmpp.capabilitiesFor(peer);
      resolution = resolveTrack(requested: chosen, capabilities: caps);
    }

    if (chosen == Track.none) {
      final alternative =
          resolution.alternative ??
          (mucEncryptable || !isGroup ? Track.standard : Track.none);
      if (_disposed) return null;
      // Asked once per conversation, not once per message.
      final db = _db;
      final acknowledged = await db.plaintextAcknowledged(peerStr);
      if (_disposed) return null;
      if (!acknowledged) {
        final agreed = await confirm.confirmPlaintext(
          contact: peerStr,
          alternative: alternative,
        );
        if (!agreed || _disposed) return null;
        await db.acknowledgePlaintext(peerStr);
      }
    } else if (!resolution.canSend) {
      // Refuse and explain. Nothing is sent here, and nothing is sent on
      // another track without a separate decision from the user.
      final alternative = resolution.alternative ?? Track.standard;
      if (_disposed || resolution.blocked == null) return null;
      final substituted = await confirm.askTrackSubstitute(
        blocked: resolution.blocked!,
        alternative: alternative,
      );
      if (substituted == null || _disposed) return null;
      if (substituted == Track.none) {
        // Deliberate downgrade to plaintext from the substitute dialog.
        final agreed = await confirm.confirmPlaintext(
          contact: peerStr,
          alternative: Track.standard,
        );
        if (!agreed || _disposed) return null;
      }
      chosen = substituted;
    }
    return chosen;
  }

  @override
  Future<ChatSendResult> sendText(
    String body, {
    required AppLocalizations l10n,
    required void Function() onQueued,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  }) async {
    final text = body.trim();
    if (text.isEmpty || _disposed) return const ChatSendResult();
    final track =
        options.pinnedTrack ??
        await _db.trackOverride(peerJid) ??
        await appPrefs.globalTrack();
    var chosen = track;
    final xmpp = _xmpp;
    final peerStr = peerJid;
    final peer = JID.fromString(peerStr).toBare();
    // Public / anonymous rooms: plaintext only (Conversations).
    if (isGroup && !mucEncryptable) chosen = Track.none;

    // Conversations nextCounterpart: MUC PM is type=chat to room/nick.
    final pmNick = options.mucPmNick;
    final mucPm = isGroup && pmNick != null && pmNick.isNotEmpty;
    final sendTo = mucPm ? JID.fromString('$peerStr/$pmNick') : peer;
    final messageType = mucPm ? 'chat' : (isGroup ? 'groupchat' : 'chat');
    if (mucPm) chosen = Track.none;

    // Queue the row *before* resolving the track.
    //
    // [resolveTrackForSend] reads the peer's PEP device list and probes a
    // bundle per device, which on an account with a long history is tens of
    // seconds. The message must not be invisible for that long, so the bubble
    // goes up now carrying the track the composer is set to, and the
    // resolution below either confirms it or rewrites it. The id is allocated
    // first so the row and the stanza share one [stanzaId].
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
      privateRecipient: mucPm ? pmNick : null,
    );
    if (_disposed) {
      // The page is gone, so the send below would be abandoned anyway
      // ([resolveTrackForSend] answers "cancelled" once disposed). Leaving the
      // placeholder behind would park a message on the clock forever.
      await _db.deleteOutgoingByStanzaId(peerStr, stanzaId);
      return const ChatSendResult();
    }

    // The row is local, so the composer may take the next message: holding the
    // re-entrancy guard across the whole resolution is what made a second send
    // wait on the first one's round-trips.
    onQueued();

    // Only now the part that may need the network, and may need to ask.
    final Track? resolved;
    try {
      resolved = await resolveTrackForSend(chosen);
    } catch (e, st) {
      // A lookup that throws must not strand the placeholder row on the clock.
      // The composer has already been cleared, so the visible failure belongs
      // to the bubble.
      _log.warning('resolving a track for $peerStr failed', e, st);
      return _failQueued(peerStr, stanzaId, xmpp, l10n);
    }
    if (resolved == null) {
      // Cancelled at a track dialog. The row was only ever a placeholder, so
      // drop it: a message the user chose not to send must not linger as a
      // failed bubble.
      await _db.deleteOutgoingByStanzaId(peerStr, stanzaId);
      return const ChatSendResult();
    }

    final SendOutcome outcome;
    try {
      if (resolved != chosen) {
        chosen = resolved;
        await _db.updateEncMode(
          peerStr,
          stanzaId,
          EncModeToken.forOutgoing(chosen).wire,
        );
      }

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
      outcome = reply == null
          ? await xmpp.sendOnTrack(
              sendTo,
              prepared.text,
              track: chosen,
              messageType: messageType,
              originId: stanzaId,
              threadId: threadId.isEmpty ? null : threadId,
              threadParent: threadParent.isEmpty ? null : threadParent,
            )
          : await sendReply(
              xmpp,
              to: sendTo,
              body: prepared.text,
              targetId: reply.id,
              track: chosen,
              quoteBody: reply.body,
              messageType: messageType,
              originId: stanzaId,
              threadId: threadId.isEmpty ? null : threadId,
              threadParent: threadParent.isEmpty ? null : threadParent,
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

    // Accepted onto the socket — one tick until 0184 / MUC reflection.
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
      targetId: targetId,
      emojis: next.toList(),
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
    if (row == null) return false;
    final group = chat?.isGroup ?? false;
    final xmpp = session.xmpp;
    if (row.incoming) {
      if (!group || row.roomStanzaId.isEmpty) return false;
      if (!await xmpp.canModerate(peerJid)) return false;
      final sent = await xmpp.moderateMessage(
        JID.fromString(peerJid).toBare(),
        stanzaId: row.roomStanzaId,
      );
      if (!sent) return false;
      final nick = chat?.mucNick ?? '';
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
    final wireId = group ? row.roomStanzaId : targetId;
    final sent = await xmpp.retractMessage(
      JID.fromString(peerJid).toBare(),
      targetId: wireId,
      groupchat: group,
    );
    if (!sent) return false;
    await session.messages.markRetracted(peerJid, targetId);
    return true;
  }

  /// Edits and retries must keep the original recipient and encryption track,
  /// even if the user has switched tracks or selected a different occupant.
  Future<({Track track, JID to, String type})?> _originalTarget(
    Message row, {
    bool retry = false,
  }) async {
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
    final nick = await _db.metaValue('pm:${row.stanzaId}');
    if (nick != null && (!isGroup || nick.isEmpty || requested != Track.none)) {
      return null;
    }
    final track = retry || requested == Track.none
        ? await resolveTrackForSend(requested)
        : requested;
    if (track == null || track != requested || _disposed) return null;
    final to = JID.fromString(nick == null ? peerJid : '$peerJid/$nick');
    return (
      to: to,
      type: isGroup && nick == null ? 'groupchat' : 'chat',
      track: track,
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
      final outcome = await _xmpp.sendOnTrack(
        target.to,
        body,
        track: target.track,
        messageType: target.type,
        correctionId: targetId,
        requestReceipt: false,
        threadId: row.threadId.isEmpty ? null : row.threadId,
        threadParent: row.threadParent.isEmpty ? null : row.threadParent,
      );
      if (!outcome.sent) {
        return outcome.blocked?.localizedTitle(l10n) ?? l10n.unknownReason;
      }
      await session.messages.applyCorrection(
        chatJid: peerJid,
        targetId: targetId,
        body: body,
        encMode: EncModeToken.forOutgoing(outcome.track).wire,
      );
      return null;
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
    required String fileName,
    required UploadProgress progress,
    required AppLocalizations l10n,
    String? mimeOverride,
  }) async {
    final xmpp = _xmpp;
    final peerStr = peerJid;

    final pmNick = options.mucPmNick;
    final mucPm = isGroup && pmNick != null && pmNick.isNotEmpty;
    final plainRoom = isGroup && (!mucEncryptable || mucPm);

    String? placedId;
    try {
      final track = plainRoom
          ? Track.none
          : options.pinnedTrack ??
                await _db.trackOverride(peerJid) ??
                await appPrefs.globalTrack();
      // Same resolve / substitute dialog as text (incl. MUC PQ → standard).
      final fileTrack = await resolveTrackForSend(track);
      if (fileTrack == null) return const ChatAttachResult();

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
      final sendTo = mucPm
          ? JID.fromString('$peerStr/$pmNick')
          : JID.fromString(peerStr);
      final messageType = mucPm ? 'chat' : (isGroup ? 'groupchat' : 'chat');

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
        ),
        privateRecipient: mucPm ? pmNick : null,
      );
      placedId = stanzaId;
      var lastPercent = -1;
      progress(stanzaId, 0, data.length);

      final uploaded = await xmpp.httpFiles.uploadBytes(
        data,
        fileName: fileName,
        encrypt: fileTrack != Track.none,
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

      final outcome = await xmpp.sendOnTrack(
        sendTo,
        uploaded.shareUrl,
        track: fileTrack,
        oobUrl: uploaded.shareUrl,
        messageType: messageType,
        originId: stanzaId,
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
    final target = await _originalTarget(row, retry: true);
    if (target == null) return false;
    final (:to, :type, :track) = target;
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
      if (file) {
        text = row.mediaUrl;
        if (text.isEmpty) {
          final bytes = await mediaStore.readBytes(row.localPath);
          if (bytes == null) throw StateError('Missing attachment');
          final upload = await _xmpp.httpFiles.uploadBytes(
            bytes,
            fileName: row.mediaName,
            encrypt: track != Track.none,
            mimeOverride: row.mediaMime,
          );
          text = upload.shareUrl;
          await _db.updateOutgoingFileUrl(
            peerJid,
            token,
            body: text,
            mediaUrl: text,
          );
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
        if (bytes == null || row.mediaUrl.isEmpty) {
          throw StateError('Missing sticker');
        }
        final item = stickerItemForMessageMeta(
          stickerMeta,
          sources: <String>[row.mediaUrl],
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
      final outcome = row.replyTo.isEmpty
          ? await _xmpp.sendOnTrack(
              to,
              text,
              track: track,
              messageType: type,
              originId: token,
              oobUrl: file ? row.mediaUrl : null,
              threadId: row.threadId.isEmpty ? null : row.threadId,
              threadParent: row.threadParent.isEmpty ? null : row.threadParent,
              sticker: retrySticker,
            )
          : await sendReply(
              _xmpp,
              to: to,
              body: text,
              targetId: row.replyTo,
              quoteBody: row.replyBody,
              track: track,
              messageType: type,
              originId: token,
              threadId: row.threadId.isEmpty ? null : row.threadId,
              threadParent: row.threadParent.isEmpty ? null : row.threadParent,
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
        deliveryError: e.toString(),
      );
      return false;
    }
  }

  /// Sends a saved sticker on the current track.
  ///
  /// A square, still, decodable image is sent as an XEP-0449 sticker (marker
  /// + XEP-0447 file-sharing) so every conforming client draws it inline.
  /// Stickers that predate that envelope or cannot meet its rules (non-square,
  /// animated, oversized) keep the original encrypted-image path rather than
  /// becoming unsendable.
  @override
  Future<ChatAttachResult> sendSticker(
    SavedSticker sticker, {
    String threadId = '',

    required AppLocalizations l10n,
  }) async {
    final xmpp = _xmpp;
    final peerStr = peerJid;

    final pmNick = options.mucPmNick;
    final mucPm = isGroup && pmNick != null && pmNick.isNotEmpty;
    final plainRoom = isGroup && (!mucEncryptable || mucPm);

    try {
      final fresh = await _db.stickerById(sticker.id);
      if (fresh == null) return const ChatAttachResult();
      final bytes = fresh.image;
      final format = sniffStickerFormat(bytes);
      final dimensions = stickerPixelDimensions(bytes);
      final hash = await stickerSha256Base64(bytes);
      final item = StickerItem(
        id: 'saved-${fresh.id}',
        description: '🖼',
        mediaType: format.mediaType,
        size: bytes.length,
        width: dimensions?.width ?? 0,
        height: dimensions?.height ?? 0,
        integrity: StickerIntegrity(
          algorithm: StickerIntegrity.sha256,
          value: hash,
        ),
      );
      final candidate = StickerCandidate(item: item, bytes: bytes);
      final xepShape = stickerSendShape(
        candidate: candidate,
        sourceUris: const <String>['https://example.invalid/sticker'],
      );

      final track = plainRoom
          ? Track.none
          : options.pinnedTrack ??
                await _db.trackOverride(peerJid) ??
                await appPrefs.globalTrack();
      final fileTrack = await resolveTrackForSend(track);
      if (fileTrack == null) return const ChatAttachResult();

      if (xepShape != null) {
        final now = DateTime.now();
        var shareUrl = '';
        if (stickerLinkUsable(
          url: fresh.plainUrl,
          uploadedAt: fresh.plainUploadedAt,
          kind: StickerSendKind.plain,
          now: now,
        )) {
          shareUrl = fresh.plainUrl.trim();
        } else {
          if (!await xmpp.httpFiles.isAvailable()) {
            return const ChatAttachResult(uploadUnavailable: true);
          }
          final uploaded = await xmpp.httpFiles.uploadBytes(
            bytes,
            fileName: stickerUploadName(fresh.id, format.mediaType),
            encrypt: false,
            mimeOverride: format.mediaType,
          );
          shareUrl = uploaded.shareUrl;
          await _db.rememberStickerLink(
            id: fresh.id,
            kind: StickerSendKind.plain,
            url: shareUrl,
            uploadedAt: DateTime.now(),
          );
        }
        final shape = stickerSendShape(
          candidate: candidate,
          sourceUris: <String>[shareUrl],
        );
        if (shape != null) {
          return await _deliverSticker(
            xmpp: xmpp,
            peerStr: peerStr,
            pmNick: pmNick,
            mucPm: mucPm,
            track: fileTrack,
            shape: shape,
            item: item,
            bytes: bytes,
            packUri: '',
            sourceUrl: shareUrl,
            threadId: threadId,
            l10n: l10n,
          );
        }
      }

      // Legacy fallback for saved images that are not square/still stickers.
      final kind = switch (fileTrack) {
        Track.none => StickerSendKind.plain,
        Track.standard => StickerSendKind.omemo,
        Track.pq => StickerSendKind.pq,
      };
      final slot = switch (kind) {
        StickerSendKind.plain => (
          url: fresh.plainUrl,
          at: fresh.plainUploadedAt,
        ),
        StickerSendKind.omemo => (
          url: fresh.omemoUrl,
          at: fresh.omemoUploadedAt,
        ),
        StickerSendKind.pq => (url: fresh.pqUrl, at: fresh.pqUploadedAt),
      };
      late final String shareUrl;
      late final String mime;
      late final String fileName;
      if (stickerLinkUsable(
        url: slot.url,
        uploadedAt: slot.at,
        kind: kind,
        now: DateTime.now(),
      )) {
        shareUrl = slot.url.trim();
        mime = fresh.mime;
        fileName = stickerUploadName(fresh.id, fresh.mime);
      } else {
        if (!await xmpp.httpFiles.isAvailable()) {
          return const ChatAttachResult(uploadUnavailable: true);
        }
        final uploaded = await xmpp.httpFiles.uploadBytes(
          fresh.image,
          fileName: stickerUploadName(fresh.id, fresh.mime),
          encrypt: fileTrack != Track.none,
          mimeOverride: fresh.mime,
        );
        shareUrl = uploaded.shareUrl;
        mime = uploaded.mime;
        fileName = uploaded.fileName;
        final uploadedAt = DateTime.now();
        if (stickerLinkUsable(
          url: shareUrl,
          uploadedAt: uploadedAt,
          kind: kind,
          now: uploadedAt,
        )) {
          await _db.rememberStickerLink(
            id: fresh.id,
            kind: kind,
            url: shareUrl,
            uploadedAt: uploadedAt,
          );
        }
      }

      final cached = await xmpp.httpFiles.cacheLocalBytes(
        fresh.image,
        preferredName: fileName,
      );
      final sendTo = mucPm
          ? JID.fromString('$peerStr/$pmNick')
          : JID.fromString(peerStr);
      final messageType = mucPm ? 'chat' : (isGroup ? 'groupchat' : 'chat');
      final stanzaId = options.originId ?? xmpp.allocateStanzaId();
      await XmppMessageStore(_db).insertMessage(
        MessagesCompanion(
          chatJid: Value(peerStr),
          sender: const Value('me'),
          stanzaId: Value(stanzaId),
          body: Value(shareUrl),
          timestamp: Value(DateTime.now()),
          encMode: Value(EncModeToken.forOutgoing(fileTrack).wire),
          incoming: const Value(false),
          sendStatus: const Value(MessageSendStatus.waiting),
          mediaUrl: Value(shareUrl),
          mediaMime: Value(mime),
          mediaName: Value(fileName),
          localPath: Value(cached.path),
        ),
        privateRecipient: mucPm ? pmNick : null,
      );

      final outcome = await xmpp.sendOnTrack(
        sendTo,
        shareUrl,
        track: fileTrack,
        oobUrl: shareUrl,
        messageType: messageType,
        originId: stanzaId,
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
    } catch (e) {
      return ChatAttachResult(error: '$e');
    }
  }

  /// Sends one sticker from an installed XEP-0449 pack.
  Future<ChatAttachResult> sendStickerPackItem({
    required StickerPackRecord record,
    required StickerItem item,
    required Uint8List bytes,
    String threadId = '',
    required AppLocalizations l10n,
  }) async {
    final xmpp = _xmpp;
    final peerStr = peerJid;
    final pmNick = options.mucPmNick;
    final mucPm = isGroup && pmNick != null && pmNick.isNotEmpty;
    final plainRoom = isGroup && (!mucEncryptable || mucPm);
    try {
      final track = plainRoom
          ? Track.none
          : options.pinnedTrack ??
                await _db.trackOverride(peerJid) ??
                await appPrefs.globalTrack();
      final fileTrack = await resolveTrackForSend(track);
      if (fileTrack == null) return const ChatAttachResult();
      final candidate = StickerCandidate(item: item, bytes: bytes);
      final shape = stickerSendShape(
        candidate: candidate,
        pack: record.pack.location,
      );
      if (shape == null) {
        return ChatAttachResult(failureReason: l10n.stickerCannotSend);
      }
      String sourceUrl = '';
      for (final raw in item.sources) {
        final source = raw.trim();
        final lower = source.toLowerCase();
        if (lower.startsWith('https://') || lower.startsWith('http://')) {
          sourceUrl = source;
          break;
        }
      }
      if (sourceUrl.isEmpty) {
        return ChatAttachResult(failureReason: l10n.stickerCannotSend);
      }
      return await _deliverSticker(
        xmpp: xmpp,
        peerStr: peerStr,
        pmNick: pmNick,
        mucPm: mucPm,
        track: fileTrack,
        shape: shape,
        item: item,
        bytes: bytes,
        packUri: record.pack.uri,
        sourceUrl: sourceUrl,
        threadId: threadId,
        l10n: l10n,
      );
    } catch (e) {
      return ChatAttachResult(error: '$e');
    }
  }

  Future<ChatAttachResult> _deliverSticker({
    required XmppService xmpp,
    required String peerStr,
    required String? pmNick,
    required bool mucPm,
    required Track track,
    required StickerSendShape shape,
    required StickerItem item,
    required Uint8List bytes,
    required String packUri,
    required String sourceUrl,
    required String threadId,
    required AppLocalizations l10n,
  }) async {
    final format = sniffStickerFormat(bytes);
    final sentItem = StickerItem(
      id: item.id,
      name: item.name,
      description: item.description,
      mediaType: format.mediaType,
      size: bytes.length,
      width: item.width,
      height: item.height,
      integrity: item.integrity,
      sources: item.sources,
      suggestions: item.suggestions,
      packId: item.packId,
    );
    final marker = stickerMessageMetaForItem(
      sentItem,
      packUri: packUri,
    ).encode();
    final extension = switch (format.mediaType) {
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      _ => 'png',
    };
    final cached = await xmpp.httpFiles.cacheLocalBytes(
      bytes,
      preferredName: 'sticker.$extension',
    );
    final sendTo = mucPm
        ? JID.fromString('$peerStr/$pmNick')
        : JID.fromString(peerStr);
    final messageType = mucPm ? 'chat' : (isGroup ? 'groupchat' : 'chat');
    final stanzaId = options.originId ?? xmpp.allocateStanzaId();
    await XmppMessageStore(_db).insertMessage(
      MessagesCompanion(
        chatJid: Value(peerStr),
        sender: const Value('me'),
        stanzaId: Value(stanzaId),
        body: Value(shape.cleartextBody),
        timestamp: Value(DateTime.now()),
        encMode: Value(EncModeToken.forOutgoing(track).wire),
        incoming: const Value(false),
        sendStatus: const Value(MessageSendStatus.waiting),
        mediaUrl: Value(sourceUrl),
        mediaMime: Value(format.mediaType),
        mediaName: Value(marker),
        localPath: Value(cached.path),
        threadId: Value(threadId),
      ),
      privateRecipient: mucPm ? pmNick : null,
    );
    final outcome = await xmpp.sendOnTrack(
      sendTo,
      shape.cleartextBody,
      track: track,
      oobUrl: sourceUrl,
      messageType: messageType,
      originId: stanzaId,
      sticker: shape,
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
  }
}
