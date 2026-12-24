// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/domain/conversation/notify_policy.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/protocols/xmpp/chat/auto_reply.dart';
import 'package:resonchat/protocols/xmpp/chat/read_marker_target.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

/// All subscriptions belong to the session, including during cold start.
class XmppInbound {
  XmppInbound(this.session);
  final XmppSession session;
  final _lastCapabilities = <String, ChatCapabilities>{};
  final _advice = StreamController<TrackAdvice>.broadcast();
  Stream<TrackAdvice> get advice => _advice.stream;
  CapabilityService? _caps;
  Future<void> dispose() => _advice.close();

  /// 1:1 markers name the peer's bare JID. A room marker's `from` is
  /// `room/nick`; only a private non-anonymous room records that nick's real
  /// JID, and only when the occupant list publishes one.
  Future<void> _noteReadReceipt(
    XmppSession session,
    ReadReceipt receipt,
  ) async {
    final bare = receipt.from.toBare().toString();
    final nick = receipt.from.resource;
    final chat = await session.db.getChat(bare);
    // 1:1 markers arrive from the peer's full JID as often as from its bare
    // JID (Gajim, for one, always adds its resource). The resource is only a
    // room nick inside an actual room, so a non-group chat takes the same
    // path either way. A missing row cannot be a room we have joined.
    if (readMarkerTarget(chatIsGroup: chat?.isGroup) ==
        ReadMarkerTarget.direct) {
      await session.db.markDisplayed(bare, receipt.stanzaId);
      return;
    }
    if (chat == null || nick.isEmpty || !chat.mucPrivateNonAnonymous) return;
    if (nick == chat.mucNick) return;
    final members = await session.xmpp.roomDisplayMembers(bare);
    String? real;
    for (final occupant in members) {
      final jid = occupant.realJid?.trim() ?? '';
      if (occupant.nick == nick && jid.isNotEmpty) {
        real = jid;
        break;
      }
    }
    if (real == null) return;
    final mine = session.xmpp.myJid;
    if (mine != null && real.toLowerCase() == mine.toLowerCase()) return;
    await session.db.noteGroupRead(
      chatJid: bare,
      markerId: receipt.stanzaId,
      readerJid: real,
    );
  }

  void attachCapabilities() {
    final xmpp = session.xmpp;
    final tracks = session.tracks;
    if (tracks == null) return;
    final caps = CapabilityService(
      tracks: () => tracks,
      ourDeviceId: () async => xmpp.omemo?.getDeviceId(),
      ourPqDevices: () async {
        final b = xmpp.bTrack;
        final id = b?.deviceId;
        return (b?.ready ?? false) && id != null ? {id} : const <int>{};
      },
    );
    xmpp.attachCapabilities(caps);

    _caps = caps;
  }

  Future<void> bind() async {
    final db = session.db;
    final xmpp = session.xmpp;
    final subscriptions = session.subs;
    xmpp.knownContact = (bare) async => await db.rosterEntry(bare) != null;
    await session.loadSharing(appPrefs);
    await session.refreshBlockedContacts();
    subscriptions.add(
      xmpp.capabilityChanges.listen((jid) {
        _caps?.invalidate(jid);
        unawaited(_noticeCapabilityChange(session, jid));
      }),
    );
    subscriptions.add(
      xmpp.deliveryReceipts.listen((receipt) {
        unawaited(
          db.markDelivered(receipt.from.toBare().toString(), receipt.stanzaId),
        );
      }),
    );
    subscriptions.add(
      xmpp.readReceipts.listen((receipt) {
        unawaited(_noteReadReceipt(session, receipt));
      }),
    );
    unawaited(_syncPendingRequests(session));
    for (final jid in xmpp.pendingOutgoingRequests) {
      unawaited(db.addOutgoingRequest(jid));
    }
    subscriptions.add(
      xmpp.outgoingRequests.listen((jid) async {
        await db.addOutgoingRequest(jid.toBare().toString());
      }),
    );
    subscriptions.add(
      xmpp.incomingRequests.listen((jid) async {
        await db.addIncomingRequest(jid.toBare().toString());
      }),
    );
    subscriptions.add(
      xmpp.roomInvites.listen((invite) async {
        final sender = invite.inviter?.toBare().toString() ?? '';
        if (!await appPrefs.strangerInvites() && !await db.knownPeer(sender)) {
          return;
        }
        await db.upsertRoomInvitation(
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
    subscriptions.add(
      xmpp.inbound.listen((msg) => unawaited(_acceptInbound(session, msg))),
    );
  }

  /// Downloads a received sticker's verified bytes into the media store so
  /// its bubble can draw immediately and "save to stickers" can use it.
  Future<void> _hydrateStickerMessage(
    XmppSession session,
    String chatJid,
    InboundMessage msg,
    StickerMessageMeta meta,
  ) async {
    try {
      final row = await session.db.messageWithStanzaId(chatJid, msg.storageId);
      if (row == null || row.localPath.isNotEmpty) return;
      await session.stickerPacks.hydrateMessage(
        messageId: row.id,
        meta: meta,
        sourceUrl: msg.mediaUrl,
      );
    } catch (e) {
      Logger('XmppInbound').fine('sticker hydration failed: $e');
    }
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
          await session.db.trackOverride(bare) ?? await appPrefs.globalTrack();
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

  Future<void> _acceptInbound(XmppSession session, InboundMessage msg) async {
    final db = session.db;
    final ownBare = session.xmpp.myJid;
    final chatJid = msg.chatJidFor(ownBare);
    final prior = await db.getChat(chatJid);
    // A sender-controlled stanza type alone cannot turn a request into a room.
    if (msg.type == 'groupchat' &&
        prior?.isGroup != true &&
        await session.xmpp.groupChatState(chatJid) == null) {
      return;
    }
    final stranger =
        msg.type != 'groupchat' &&
        msg.from.toBare().toString() != ownBare &&
        prior?.isGroup != true &&
        !await db.knownPeer(chatJid);
    if (stranger) {
      final policy = await appPrefs.strangerMessages();
      if (policy == StrangerMessages.ignore) return;
      if (policy == StrangerMessages.review && msg.reactions == null) {
        await db.reviewPeer(chatJid);
      }
    } else if (await db.metaValue('request:$chatJid') != null) {
      await db.deleteMetaValue('request:$chatJid');
    }
    String? senderAffiliation;
    if (msg.peerTrans != null &&
        msg.type == 'groupchat' &&
        msg.from.resource.isNotEmpty) {
      final room = await session.xmpp.groupChatState(chatJid);
      senderAffiliation = room?.members[msg.from.resource]?.affiliation.value;
    }
    final result = await session.messages.storeInbound(
      msg,
      ownBare: ownBare,
      senderAffiliation: senderAffiliation,
    );
    if (msg.reactions != null) session.invalidate(SessionUpdate.reactions);
    if (msg.encryptionError == null && msg.mediaName.isNotEmpty) {
      final sticker = StickerMessageMeta.parse(msg.mediaName);
      if (sticker != null && msg.mediaUrl.isNotEmpty) {
        unawaited(_hydrateStickerMessage(session, chatJid, msg, sticker));
      }
    }
    if (result == InboundResult.silent) return;

    final chat = await db.getChat(chatJid);
    final isGroup = chat?.isGroup ?? msg.type == 'groupchat';
    final privateMessage =
        isGroup && msg.type == 'chat' && msg.from.resource.isNotEmpty;
    final chatKey = ChatRef(
      accountId: session.account.id,
      conversationId: chatJid,
    ).key;
    final reading = session.visibility.isReading(chatKey);
    final foreground = session.visibility.foreground;

    final exceptSender = await _senderStillNotifies(
      session: session,
      chat: chat,
      isGroup: isGroup,
      roomJid: chatJid,
      nick: msg.from.resource,
    );
    final policy = NotifyPolicy(
      sender: NotifyIdentity(
        jid: msg.from.toString(),
        nickname: isGroup && msg.from.resource.isNotEmpty
            ? msg.from.resource
            : null,
      ),
      me: NotifyIdentity(
        jid: ownBare ?? '',
        nickname: isGroup
            ? (chat?.mucNick.isNotEmpty == true ? chat!.mucNick : null)
            : null,
      ),
      body: msg.encryptionError != null ? '' : msg.body,
      muted: chat?.muted ?? false,
      alwaysNotify: isGroup ? (chat?.alwaysNotify ?? true) : true,
      exceptSender: exceptSender,
      archived: chat?.archived ?? false,
      isGroup: isGroup,
      carbon: msg.isCarbonCopy,
      undecryptable: msg.encryptionError != null,
      blocked: session.xmpp.blockedJids.contains(chatJid),
      appInForeground: foreground,
      reading: reading,
      privateMessage: privateMessage,
    );

    final decision = decide(policy);
    if (decision.countsAsUnread) {
      await db.markChatUnread(
        chatJid,
        arrivedAt: msg.archiveTimestamp ?? DateTime.now(),
        mentionsMe: result == InboundResult.highlighted || mentionsUser(policy),
      );
    }
    if (stranger && !await appPrefs.strangerAlerts()) return;
    if (decision.notificationBody case final body?) {
      final title = chat?.conversationName ?? chatJid;
      unawaited(
        AppNotifications.instance.post(
          accountId: session.account.id,
          chatJid: chatJid,
          title: title,
          body: body,
        ),
      );
    }
    if (stranger) return;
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
    final members = await session.xmpp.roomDisplayMembers(roomJid);
    for (final occupant in members) {
      if (occupant.nick == nick) {
        realJid = occupant.realJid;
        break;
      }
    }
    return senderIsNotifyExcept(except: except, nick: nick, realJid: realJid);
  }

  Future<void> _syncPendingRequests(XmppSession session) async {
    final db = session.db;
    final xmpp = session.xmpp;
    for (final jid in xmpp.pendingIncomingRequests) {
      await db.addIncomingRequest(jid);
    }
    for (final jid in xmpp.pendingOutgoingRequests) {
      await db.addOutgoingRequest(jid);
    }
  }
}
