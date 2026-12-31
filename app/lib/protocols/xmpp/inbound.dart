// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart'
    show CarbonDirection, ChatMarker, ChatMarkerEvent, JID;

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/domain/conversation/notify_policy.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/chat/auto_reply.dart';
import 'package:resonchat/protocols/xmpp/chat/read_marker_target.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

/// All subscriptions belong to the session, including during cold start.
class XmppInbound implements XmppInboundSink {
  XmppInbound(this.session);
  final XmppSession session;
  final _lastCapabilities = <String, ChatCapabilities>{};
  final _advice = StreamController<TrackAdvice>.broadcast();
  Stream<TrackAdvice> get advice => _advice.stream;
  Future<void> dispose() async {
    final xmpp = session.xmpp;
    if (identical(xmpp.inboundSink, this)) {
      xmpp.inboundSink = null;
      await xmpp.inboundIdle;
    }
    await _advice.close();
  }

  @override
  Future<void> storeDelivery(DeliveryReceipt receipt) async {
    await session.db.messagesDao.markDelivered(
      receipt.from.toBare().toString(),
      receipt.stanzaId,
    );
  }

  @override
  Future<void> storeRead(ReadReceipt receipt) =>
      _storeRead(receipt, retry: true);

  /// Whether a displayed marker came from our own account.
  ///
  /// Direct markers use the stanza sender. Room markers must carry our own
  /// real JID in [ChatMarkerEvent.roomReader]; the current MUC nickname is
  /// never evidence for a historical or cross-device event. Live room readers
  /// come from validated room members and archived readers come from the
  /// server's `muc#user` item.
  bool _ownAccountMarker(ChatMarkerEvent event, String own) {
    final ownLower = own.toLowerCase();
    if (event.from.toBare().toString().toLowerCase() == ownLower) return true;
    final reader = event.roomReader?.toBare().toString().toLowerCase();
    return event.messageType == 'groupchat' &&
        reader != null &&
        reader == ownLower;
  }

  /// Whether a marker may update a PQ-protected target.
  ///
  /// Only a marker opened from an authenticated SCE envelope or produced by
  /// our own account is evidence. MAM and Carbon only prove how the server
  /// forwarded the marker, not that the peer's control element was
  /// authenticated. A peer marker wrapped in either is checked against the
  /// addressed message before it can affect a PQ-protected row.
  bool _markerMayUpdateProtectedTarget(ChatMarkerEvent event, String own) =>
      event.authenticated || _ownAccountMarker(event, own);

  Future<void> _storeRead(ReadReceipt receipt, {required bool retry}) async {
    final event = receipt.marker;
    final batch = receipt.batch;
    final db = session.db;
    final xmpp = session.xmpp;
    final own = session.account.userId;
    final from = event.from.toBare().toString();
    final to = event.to?.toBare().toString();
    final archive = event.archive?.toString();
    final group = event.messageType == 'groupchat';
    final sent = from == own && to != null && to != own;
    final carbon = event.carbonDirection;
    if (event.type != ChatMarker.displayed ||
        event.id.trim().isEmpty ||
        (xmpp.myJid != null && xmpp.myJid != own) ||
        !const {
          null,
          'chat',
          'normal',
          'groupchat',
        }.contains(event.messageType) ||
        (batch == null) != (archive == null) ||
        (archive != null &&
            (carbon != null || archive != (group ? from : own))) ||
        (batch?.purpose == ArchivePurpose.roomCatchUp && !group) ||
        (batch?.purpose == ArchivePurpose.accountCatchUp && group) ||
        (carbon != null &&
            (group ||
                to == null ||
                (carbon == CarbonDirection.sent ? from != own : to != own))) ||
        (sent &&
            (group || (carbon != CarbonDirection.sent && archive != own))) ||
        (!sent && to != null && to != own)) {
      return;
    }
    final bare = sent ? to : from;
    if (xmpp.blockedJids.contains(bare)) return;
    void missing() {
      if (retry && batch != null && batch.purpose != ArchivePurpose.history) {
        batch.retryAfterPaging(() => _storeRead(receipt, retry: false));
      }
    }

    final chat = await db.conversationsDao.getChat(bare);
    if (chat == null) return missing();
    if (chat.isGroup != group) return; // Including PM markers in a room.
    Message? target;
    if (readMarkerTarget(chatIsGroup: chat.isGroup) ==
        ReadMarkerTarget.direct) {
      if (event.sender != null) return;
      if (!sent) {
        if (!_markerMayUpdateProtectedTarget(event, own)) {
          final target = await db.messagesDao.outgoingMarkerTarget(
            bare,
            event.id,
          );
          if (target != null && isPqProtectedWire(target.encMode)) return;
        }
        if (await db.messagesDao.markDisplayed(bare, event.id) == 0) missing();
        return;
      }
      target = await db.messagesDao.receivedMarkerTarget(bare, event.id);
    } else {
      final reader = event.roomReader?.toBare().toString();
      final author = event.sender;
      if (reader == null ||
          !reader.contains('@') ||
          !event.from.isFull() ||
          !chat.mucPrivateNonAnonymous ||
          !xmpp.membership.isPrivateNonAnonymous(bare) ||
          (author != null &&
              (!author.isFull() || !author.bareCompare(event.from)))) {
        return;
      }
      final state = await xmpp.groupChatState(bare);
      if (state == null ||
          !state.joined ||
          state.roomJid.toString() != bare ||
          state.nick == null ||
          state.nick != chat.mucNick) {
        return;
      }
      if (archive == null &&
          event.from.resource == state.nick &&
          reader != own) {
        return;
      }
      target = await db.messagesDao.groupMarkerTarget(
        bare,
        event.id,
        author: author == null
            ? null
            : author.resource == state.nick && archive == null
            ? 'me'
            : author.toString(),
      );
      if (target == null) return missing();
      if (!_markerMayUpdateProtectedTarget(event, own) &&
          isPqProtectedWire(target.encMode)) {
        return;
      }
      if (reader != own) {
        await db.messagesDao.noteGroupRead(
          target: target,
          readerJid: reader,
          audience: xmpp.membership.readAudience(bare, state, own),
        );
        return;
      }
    }
    if (batch?.purpose == ArchivePurpose.history) return;
    if (target == null) return missing();
    if (!target.incoming || chat.covers(target.timestamp, target.id)) return;
    await db.conversationsDao.markChatRead(
      bare,
      at: target.timestamp,
      throughId: target.id,
    );
    if ((await db.conversationsDao.getChat(bare))?.unreadCount == 0) {
      batch?.readThrough(bare, target.timestamp);
      await AppNotifications.instance.cancelChat(
        accountId: session.account.id,
        chatJid: bare,
      );
    }
  }

  Future<void> bind() async {
    final db = session.db;
    final xmpp = session.xmpp;
    final subscriptions = session.subs;
    xmpp.knownContact = (bare) async =>
        await db.contactsDao.rosterEntry(bare) != null;
    await session.loadSharing(globalDatabase);
    await session.refreshBlockedContacts();
    await db.contactsDao.resolveGrantedSubscriptions();
    subscriptions.add(
      xmpp.capabilityChanges.listen((jid) {
        unawaited(_noticeCapabilityChange(session, jid));
      }),
    );
    subscriptions.add(
      xmpp.roomInvites.listen((invite) async {
        final sender = invite.inviter?.toBare().toString() ?? '';
        if (!await globalDatabase.preferencesDao.strangerInvites() &&
            !await db.conversationsDao.knownPeer(sender)) {
          return;
        }
        await db.roomsDao.upsertRoomInvitation(
          roomJid: invite.roomJid.toBare().toString(),
          fromJid: invite.inviter?.toBare().toString() ?? '',
          password: invite.password,
          reason: invite.reason,
        );
      }),
    );

    subscriptions.add(
      xmpp.blocklistChanges.listen((change) async {
        switch (change) {
          case BlocklistBlocked(:final jids):
            await applyBlockPush(db, jids);
          case BlocklistUnblocked(:final jids):
            await applyUnblockPush(db, jids);
          case BlocklistCleared():
            await applyUnblockPush(db, const {});
        }
        await session.refreshBlockedContacts();
      }),
    );
    xmpp.inboundSink = this;
  }

  /// Re-resolves one conversation after a PEP change and records any advice
  /// worth showing.
  ///
  /// Deliberately does **not** touch the stored track. A message's protocol
  /// changing for the same contact without the user doing anything looks like a
  /// bug, and they have no way to tell it apart from their choice being
  /// overridden.
  ///
  /// The previous snapshot is kept so only real transitions are reported. Without
  /// it, every PEP notification would re-announce the same situation.
  Future<void> _noticeCapabilityChange(XmppSession session, JID jid) async {
    final bare = jid.toBare().toString();
    final cacheKey = '${session.account.id}\x1f$bare';
    final before = _lastCapabilities[cacheKey];
    try {
      final after = await session.xmpp.capabilitiesFor(jid);
      if (after == null) return;
      _lastCapabilities[cacheKey] = after;
      final chosen =
          await session.db.conversationsDao.trackOverride(bare) ??
          await globalDatabase.preferencesDao.globalTrack();
      final track = chosen;
      final advice = compareCapabilities(
        chatJid: bare,
        chosen: track,
        previous: before ?? after,
        current: after,
      );
      if (advice != null && !_advice.isClosed) _advice.add(advice);
    } catch (e) {
      Logger('AppWiring').fine('capability re-resolve for $bare failed: $e');
    }
  }

  @override
  Future<bool> storeMessage(InboundMessage msg, ArchiveBatch? batch) async {
    final db = session.db;
    final ownBare = session.xmpp.myJid ?? session.account.userId;
    if (!msg.validFor(ownBare)) return false;
    final chatJid = msg.chatJidFor(ownBare);
    final prior = await db.conversationsDao.getChat(chatJid);
    // A sender-controlled stanza type alone cannot turn a request into a room.
    if (msg.type == 'groupchat' &&
        prior?.isGroup != true &&
        await session.xmpp.groupChatState(chatJid) == null) {
      return false;
    }
    final stranger =
        msg.type != 'groupchat' &&
        msg.from.toBare().toString() != ownBare &&
        prior?.isGroup != true &&
        !await db.conversationsDao.knownPeer(chatJid);
    if (stranger) {
      final policy = await globalDatabase.preferencesDao.strangerMessages();
      if (policy == StrangerMessages.ignore) return false;
      if (policy == StrangerMessages.review && msg.reactions == null) {
        await db.conversationsDao.reviewPeer(chatJid);
      }
    } else if (await db.metadataDao.metaValue('request:$chatJid') != null) {
      await db.metadataDao.deleteMetaValue('request:$chatJid');
    }
    String? senderAffiliation;
    if (msg.peerTrans != null &&
        msg.type == 'groupchat' &&
        msg.from.resource.isNotEmpty) {
      final room = await session.xmpp.groupChatState(chatJid);
      senderAffiliation = room?.members[msg.from.resource]?.affiliation.value;
    }
    final chatKey = ChatRef(
      accountId: session.account.id,
      conversationId: chatJid,
    ).key;
    final stamp = msg.archiveTimestamp ?? DateTime.now();
    String? preview;
    var cleared = false;
    // Deduplication, the stored row and its badge must commit together. If a
    // write fails the next pull must be able to retry the entire arrival.
    final result = await db.transaction(() async {
      final result = await session.messages.storeInbound(
        msg,
        ownBare: ownBare,
        senderAffiliation: senderAffiliation,
      );
      if (result == InboundResult.silent) return result;
      final chat = await db.conversationsDao.getChat(chatJid);
      if (chat == null) return InboundResult.silent;
      if (result == InboundResult.read) {
        cleared = chat.unreadCount == 0;
        return result;
      }
      if (chat.lastReadAt.isAfter(stamp)) return result;
      final policy = await _arrivalPolicy(msg, chat, chatKey, ownBare);
      final decision = decide(policy);
      // Even at the bottom the new row has not been laid out yet. Preserve
      // its badge if a keyboard, route or lifecycle change hides it first.
      if (decision.countsAsUnread ||
          (decision.reason == NotifyReason.readingThisConversation &&
              !chat.archived)) {
        await db.conversationsDao.markChatUnread(
          chatJid,
          arrivedAt: stamp,
          mentionsMe:
              result == InboundResult.highlighted || mentionsUser(policy),
        );
      }
      if (!stranger || await globalDatabase.preferencesDao.strangerAlerts()) {
        preview = decision.notificationBody;
      }
      return result;
    });
    if (msg.reactions != null) session.invalidate(SessionUpdate.reactions);
    if (result == InboundResult.silent) return false;
    if (result == InboundResult.read) {
      batch?.readThrough(chatJid, stamp);
      if (cleared) {
        unawaited(
          AppNotifications.instance.cancelChat(
            accountId: session.account.id,
            chatJid: chatJid,
          ),
        );
      }
      return false;
    }
    if (preview case final body?) {
      if (batch == null) {
        unawaited(post(chatJid, prior?.conversationName ?? chatJid, body));
      } else {
        batch.notify(chatJid, stamp, () async {
          final chat = await db.conversationsDao.getChat(chatJid);
          if (chat == null ||
              chat.unreadCount == 0 ||
              (!chat.isGroup && chat.lastActivity.isAfter(stamp)) ||
              chat.lastReadAt.isAfter(stamp)) {
            return;
          }
          // The user may have opened or muted this chat during paging.
          final decision = decide(
            await _arrivalPolicy(msg, chat, chatKey, ownBare),
          );
          if (decision.notificationBody != null &&
              identical(session.xmpp.inboundSink, this)) {
            await post(chatJid, chat.conversationName, body);
          }
        });
      }
    }
    final isGroup = prior?.isGroup == true || msg.type == 'groupchat';
    if (!stranger && !msg.fromArchive && !msg.isCarbonCopy) {
      unawaited(
        handleXmppAutoReply(
          session: session,
          msg: msg,
          chatJid: chatJid,
          isGroup: isGroup,
          ownBare: ownBare,
        ),
      );
    }
    // A room nick may have changed hands since a private message was sent.
    return !isGroup;
  }

  Future<void> post(String chatJid, String title, String body) =>
      AppNotifications.instance.post(
        accountId: session.account.id,
        chatJid: chatJid,
        title: title,
        body: body,
      );

  Future<NotifyPolicy> _arrivalPolicy(
    InboundMessage msg,
    Chat chat,
    String chatKey,
    String ownBare,
  ) async {
    final isGroup = chat.isGroup;
    final chatJid = chat.jid;
    final exceptSender = await _senderStillNotifies(
      session: session,
      chat: chat,
      isGroup: isGroup,
      roomJid: chatJid,
      nick: msg.from.resource,
    );
    return NotifyPolicy(
      sender: NotifyIdentity(
        jid: msg.from.toString(),
        nickname: isGroup && msg.from.resource.isNotEmpty
            ? msg.from.resource
            : null,
      ),
      me: NotifyIdentity(
        jid: ownBare,
        nickname: isGroup && chat.mucNick.isNotEmpty ? chat.mucNick : null,
      ),
      body: msg.encryptionError != null ? '' : msg.body,
      muted: chat.muted,
      alwaysNotify: !isGroup || chat.alwaysNotify,
      exceptSender: exceptSender,
      archived: chat.archived,
      isGroup: isGroup,
      undecryptable: msg.encryptionError != null,
      blocked: session.xmpp.blockedJids.contains(chatJid),
      appInForeground: session.visibility.foreground,
      reading: session.visibility.isReading(chatKey),
      privateMessage:
          isGroup && msg.type == 'chat' && msg.from.resource.isNotEmpty,
    );
  }

  /// True when [nick] is on this group's Still notify list.
  Future<bool> _senderStillNotifies({
    required XmppSession session,
    required Chat? chat,
    required bool isGroup,
    required String roomJid,
    required String nick,
  }) async {
    if (!isGroup || chat == null) return false;
    final mode = chatNotifyModeOf(
      muted: chat.muted,
      alwaysNotify: chat.alwaysNotify,
    );
    if (!mode.isSilenced) return false;
    final except = decodeNotifyExcept(chat.notifyExcept);
    if (except.isEmpty || nick.isEmpty) return false;
    String? realJid;
    final members = await session.xmpp.membership.displayMembers(roomJid);
    for (final occupant in members) {
      if (occupant.nick == nick) {
        realJid = occupant.realJid;
        break;
      }
    }
    return senderIsNotifyExcept(except: except, nick: nick, realJid: realJid);
  }
}
