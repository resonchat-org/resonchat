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
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/l10n/track_label.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/chat/reactions.dart';
import 'package:resonchat/protocols/xmpp/chat/replies.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_image.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_link.dart';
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

typedef ReviewTrustFn = Future<bool> Function();

/// The user-facing questions [ChatViewModel.resolveTrackForSend] may need
/// answered. The page implements them (and must answer "no" once it is gone).
class ChatTrackConfirm {
  const ChatTrackConfirm({
    required this.confirmPlaintext,
    required this.askTrackSubstitute,
    this.reviewTrust,
  });

  final ConfirmPlaintextFn confirmPlaintext;
  final AskTrackSubstituteFn askTrackSubstitute;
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
  Future<bool> Function()? get _onTrustRequired => options.confirm?.reviewTrust;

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
  /// Plaintext and classic OMEMO capability changes may ask via [confirm]. PQ
  /// follows the selected track into the real encryptor, so an inconclusive
  /// discovery does not prevent the send from being attempted. Returns null
  /// when the user declined or the view model is gone.
  Future<Track?> resolveTrackForSend(Track track) async {
    var chosen = track;
    final xmpp = _xmpp;
    final peerStr = peerJid;
    final peer = JID.fromString(peerStr).toBare();

    final confirm = options.confirm;
    if (confirm == null) return null;
    // A plaintext-only room has no downgrade to confirm. Never persist a
    // waiver that would survive a later change to an encryptable room.
    if (isGroup && !mucEncryptable) return Track.none;
    final TrackResolution resolution;
    if (chosen == Track.none) {
      // Plaintext never needs a device list, including private room messages.
      resolution = const TrackResolution(track: Track.none, blocked: null);
    } else if (chosen == Track.pq) {
      // PQ follows monocles' send path: choosing PQ is enough to attempt the
      // message. The B-track encryptor owns discovery, session setup and trust;
      // a failed attempt becomes a failed bubble instead of a preflight dialog
      // that prevents a send merely because discovery was inconclusive.
      return chosen;
    } else if (isGroup) {
      resolution = await xmpp.resolveGroupchatTrack(
        roomJid: peer.toString(),
        requested: chosen,
      );
    } else {
      resolution = await xmpp.resolveDirectTrack(peer, chosen);
    }

    if (chosen == Track.none) {
      final alternative = resolution.alternative ?? Track.standard;
      // An already approved send can finish after the composer closes.
      final db = _db;
      final acknowledged = await db.plaintextAcknowledged(peerStr);
      if (!acknowledged) {
        if (_disposed) return null;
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
    String? submittedDraft,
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
    // Queue the row before any optional classic-OMEMO resolution. PQ goes
    // straight to its encryptor, while the bubble still becomes visible before
    // any network work. The id is allocated first so the row and stanza share
    // one [stanzaId].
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
      submittedDraft: submittedDraft,
    );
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
              onTrustRequired: _onTrustRequired,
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
              onTrustRequired: _onTrustRequired,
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
        opaque: fileTrack == Track.pq,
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
        fileSharingNodes: fileTrack == Track.pq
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
            opaque: track == Track.pq,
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
        if (track == Track.pq && row.localPath.isNotEmpty) {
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
      final fileSharingNodes = file && track == Track.pq && retrySticker == null
          ? [
              fileSharingNode(
                source: fileUrl,
                name: row.mediaName,
                mediaType: row.mediaMime,
                size: localBytes?.length,
              ),
            ]
          : const <StickerStanzaNode>[];
      final outcome = row.replyTo.isEmpty
          ? await _xmpp.sendOnTrack(
              to,
              text,
              track: track,
              messageType: type,
              originId: token,
              oobUrl: file ? fileUrl : null,
              threadId: row.threadId.isEmpty ? null : row.threadId,
              threadParent: row.threadParent.isEmpty ? null : row.threadParent,
              sticker: retrySticker,
              fileSharingNodes: fileSharingNodes,
              onTrustRequired: _onTrustRequired,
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
              oobUrl: file ? fileUrl : null,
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
        deliveryError: e.toString(),
      );
      return false;
    }
  }

  @override
  Future<ChatAttachResult> sendSticker(
    OutgoingSticker sticker, {
    String threadId = '',
    required AppLocalizations l10n,
    void Function()? onQueued,
  }) async {
    final xmpp = _xmpp;
    final peerStr = peerJid;
    final pmNick = options.mucPmNick;
    final mucPm = isGroup && pmNick != null && pmNick.isNotEmpty;
    final plainRoom = isGroup && (!mucEncryptable || mucPm);
    String? placedId;
    String? cachedPath;
    try {
      final selected = plainRoom
          ? Track.none
          : options.pinnedTrack ??
                await _db.trackOverride(peerJid) ??
                await appPrefs.globalTrack();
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
        ),
        privateRecipient: mucPm ? pmNick : null,
      );
      placedId = stanzaId;
      onQueued?.call();

      // Device discovery can take seconds on a large account. The local echo
      // above makes the cached sticker visible before track resolution or an
      // HTTP upload begins.
      final track = await resolveTrackForSend(selected);
      if (track == null) {
        await _db.deleteOutgoingByStanzaId(peerStr, stanzaId);
        await mediaStore.deletePath(cached.path);
        placedId = null;
        cachedPath = null;
        return const ChatAttachResult();
      }
      if (track != selected) {
        await _db.updateEncMode(
          peerStr,
          stanzaId,
          EncModeToken.forOutgoing(track).wire,
        );
      }

      StickerSendShape? shape;
      final String sourceUrl, mime, name;
      var fileSharingNodes = const <StickerStanzaNode>[];
      if (sticker.asImage) {
        mime = resource.mime;
        name = stickerUploadName(resource.id, mime);
        final kind = switch (track) {
          Track.none => StickerSendKind.plain,
          Track.standard => StickerSendKind.omemo,
          Track.pq => StickerSendKind.pq,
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
      final outcome = await xmpp.sendOnTrack(
        sendTo,
        body,
        track: track,
        oobUrl: sourceUrl,
        messageType: messageType,
        originId: stanzaId,
        sticker: shape,
        fileSharingNodes: track == Track.pq ? fileSharingNodes : const [],
        threadId: threadId.isEmpty ? null : threadId,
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
