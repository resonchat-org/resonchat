// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show ConferenceBookmark, JID;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';

class XmppConversations implements ConversationService {
  XmppConversations(Account account, this.db, this.xmpp)
    : accountId = account.id,
      _defaultNick = account.userId.split('@').first;

  final String accountId;
  final String _defaultNick;
  final AppDatabase db;
  final XmppService xmpp;

  @override
  Stream<List<Conversation>> watch({required bool archived}) =>
      (archived ? db.watchArchivedChats() : db.watchChats()).map(
        (rows) => [
          for (final row in rows)
            Conversation(
              localNickname: row.localNickname,
              id: row.jid,
              conversationName: row.conversationName,
              lastActivity: row.lastActivity,
              isGroup: row.isGroup,
              pinned: row.pinned,
              archived: row.archived,
              lastReadAt: row.lastReadAt,
              unreadCount: row.unreadCount,
              unreadMentions: row.unreadMentions,
              canEncrypt: !row.isGroup || row.mucPrivateNonAnonymous,
              notifyMode: chatNotifyModeOf(
                muted: row.muted,
                alwaysNotify: row.alwaysNotify,
              ),
            ),
        ],
      );

  @override
  Future<void> pin(String id, bool pinned) =>
      db.setChatFlag(id, pinned: pinned);
  @override
  Future<void> setNotifyMode(String id, ChatNotifyMode mode) =>
      db.setChatNotifyMode(id, mode);
  @override
  Stream<List<MessageMatch>> search(String needle, {String? conversationId}) =>
      (conversationId == null
              ? db.searchMessages(needle)
              : db.searchInChat(conversationId, needle))
          .map(
            (rows) => [
              for (final m in rows)
                MessageMatch(
                  ref: ChatRef(accountId: accountId, conversationId: m.chatJid),
                  anchor: m.stanzaId.isEmpty ? '__row_${m.id}' : m.stanzaId,
                  body: m.body,
                  timestamp: m.timestamp,
                  incoming: m.incoming,
                ),
            ],
          );

  /// A bookmark update from the server must not publish the same change back.
  @override
  Future<void> archive(String id, {bool syncBookmarks = true}) async {
    final chat = await db.getChat(id);
    if (chat == null) return;
    await AppNotifications.instance.cancelChat(
      accountId: accountId,
      chatJid: id,
    );
    await db.setDraft(id, null);
    await db.markChatRead(id);

    if (chat.isGroup) {
      final bookmark = _bookmarkFor(id);
      if (syncBookmarks && bookmark != null && bookmark.autoJoin) {
        await xmpp.publishConferenceBookmark(
          roomJid: id,
          name: bookmark.name,
          nick: bookmark.nick,
          password: bookmark.password,
          autoJoin: false,
        );
      }
      await xmpp.leaveGroupChat(id);
      // An empty nick prevents rejoining the room on reconnect.
      await db.upsertChat(id, isGroup: true, mucNick: '');
    } else if (await db.hasIncomingSubscriptionRequest(id)) {
      await xmpp.rejectSubscription(JID.fromString(id));
      await db.resolveRequest(id, outgoing: false);
    }
    await db.setChatFlag(id, archived: true);
  }

  @override
  Future<void> setUnread(String id, bool unread) async {
    if (unread) {
      await db.markChatManuallyUnread(id);
    } else {
      await db.markChatRead(id);
    }
  }

  @override
  Future<void> restore(String id) async {
    final chat = await db.getChat(id);
    if (chat == null || !chat.archived) return;
    await db.setChatFlag(id, archived: false);
    if (!chat.isGroup) return;

    final bookmark = _bookmarkFor(id);
    final nick = [
      bookmark?.nick?.trim(),
      chat.mucNick.trim(),
      _defaultNick,
    ].nonNulls.firstWhere((value) => value.isNotEmpty, orElse: () => '');
    if (nick.isEmpty) return;
    await xmpp.publishConferenceBookmark(
      roomJid: id,
      name: bookmark?.name,
      nick: nick,
      password: bookmark?.password,
      autoJoin: true,
    );
    await db.upsertChat(id, isGroup: true, mucNick: nick);
    await xmpp.joinGroupChat(id, nick);
  }

  ConferenceBookmark? _bookmarkFor(String roomJid) {
    final bare = JID.fromString(roomJid).toBare().toString();
    for (final b in xmpp.cachedBookmarks) {
      if (JID.fromString(b.jid).toBare().toString() == bare) return b;
    }
    return null;
  }
}
