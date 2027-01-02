// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:mime/mime.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/protocols/xmpp/chat/destination.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';

/// Exposes stored direct and group chats through the shared inbox interface.
class XmppConversations implements ConversationService {
  XmppConversations(Account account, this.db, this.xmpp)
    : accountId = account.id,
      _owner = account.userId;

  final String accountId;
  final String _owner;
  final AccountDatabase db;
  final XmppService xmpp;

  @override
  Future<Uint8List?> cachedAvatar(String id) async {
    // A resource identifies a device or an occupant, not the conversation.
    final key = JID.fromString(id).toBare().toString();
    return (await db.cacheDao.cachedAvatar(key))?.bytes;
  }

  @override
  Future<bool?> sendsEncrypted(String id) async {
    final chat = await db.conversationsDao.getChat(id);
    if (chat == null || chat.archived || xmpp.blockedJids.contains(id)) {
      return null;
    }
    final destination = XmppDestination(
      id,
      group: chat.isGroup,
      encryptable: chat.mucPrivateNonAnonymous,
    );
    return (await destination.selectedTrack(db)).scheme.enabled;
  }

  Future<void> answerMessage(String id, {required bool accept}) async {
    final paths = await db.conversationsDao.resolveMessageRequest(
      id,
      accept: accept,
    );
    if (paths.isNotEmpty) await mediaStore.deletePaths(paths);
  }

  @override
  Stream<List<Conversation>> watch({required bool archived}) =>
      (archived
              ? db.conversationsDao.watchArchivedChats()
              : db.conversationsDao.watchChats())
          .map(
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
                  lastReadId: row.lastReadId,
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
      db.conversationsDao.setChatFlag(id, pinned: pinned);
  @override
  Future<void> setNotifyMode(String id, ChatNotifyMode mode) =>
      db.conversationsDao.setChatNotifyMode(id, mode);
  @override
  Stream<List<MessageMatch>> search(
    String needle, {
    String? conversationId,
    HistoryFilter filter = noFilter,
  }) => db.messagesDao
      .searchMessages(
        needle,
        chatJid: conversationId,
        filtered: filter != noFilter,
        start: filter.start,
        end: filter.end,
      )
      .asyncMap((rows) async {
        final names = filter.sender.isEmpty
            ? const <String, String>{}
            : {
                for (final r in await db.contactsDao.allRosterEntries())
                  r.jid: r.name,
              };
        final matches = rows
            .where((row) {
              final m = row.message;
              return filter.matches(
                author:
                    '${m.sender} ${m.incoming ? names[m.sender.split('/').first] ?? '' : _owner}',
                time: m.timestamp,
                body: m.body,
                mime: m.mediaMime.isEmpty && m.mediaName.isNotEmpty
                    ? lookupMimeType(m.mediaName) ?? ''
                    : m.mediaMime,
                attached:
                    m.mediaName.isNotEmpty ||
                    m.mediaUrl.isNotEmpty ||
                    row.path.isNotEmpty,
              );
            })
            .map((row) => row.message);
        return [
          for (final m in filter.allMatches ? matches : matches.take(200))
            MessageMatch(
              ref: ChatRef(accountId: accountId, conversationId: m.chatJid),
              anchor: m.stanzaId.isEmpty ? '__row_${m.id}' : m.stanzaId,
              body: m.body,
              timestamp: m.timestamp,
              incoming: m.incoming,
            ),
        ];
      });

  Future<bool> leaveRoom(String id) async {
    if (await db.roomsDao.roomDestroyed(id)) {
      return xmpp.conferenceBookmark(id) == null ||
          await xmpp.retractConferenceBookmark(id);
    }
    if (xmpp.conferenceBookmark(id)?.autoJoin == true &&
        !await xmpp.publishConferenceBookmark(roomJid: id, autoJoin: false)) {
      return false;
    }
    // A push from our own publish can already have applied the change.
    if (await db.conversationsDao.clearRoomNick(id)) {
      await xmpp.leaveGroupChat(id);
    }
    return true;
  }

  @override
  Future<void> archive(String id) async {
    final chat = await db.conversationsDao.getChat(id);
    if (chat == null || (chat.isGroup && !await leaveRoom(id))) return;
    if (!chat.isGroup &&
        await db.contactsDao.hasIncomingSubscriptionRequest(id)) {
      await xmpp.rejectSubscription(JID.fromString(id));
    }
    await AppNotifications.instance.cancelChat(
      accountId: accountId,
      chatJid: id,
    );
    await db.draftsDao.setXmppDraft(id, null);
    await db.conversationsDao.markChatRead(id);

    await db.conversationsDao.setChatFlag(id, archived: true);
  }

  @override
  Future<void> setUnread(String id, bool unread) async {
    if (unread) {
      await db.conversationsDao.markChatManuallyUnread(id);
    } else {
      await db.conversationsDao.markChatRead(id);
    }
  }

  @override
  Future<void> restore(String id) async {
    final chat = await db.conversationsDao.getChat(id);
    if (chat == null || !chat.archived) return;
    await db.conversationsDao.setChatFlag(id, archived: false);
  }
}
