// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:moxxmpp/moxxmpp.dart' show JID, RosterManager, rosterManager;

import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_detect.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

/// Reduces whatever the user typed to a bare JID, or null if it is not one.
///
/// `user@example.org/phone` and `user@example.org` are the same contact for
/// roster purposes; only the bare form belongs in the roster.
String? bareJidOf(String raw) {
  final trimmed = raw.trim();
  final slash = trimmed.indexOf('/');
  final bare = slash == -1 ? trimmed : trimmed.substring(0, slash);
  final parts = bare.split('@');
  if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) return null;
  if (parts[1].contains(' ')) return null;
  return bare;
}

class XmppContacts implements ContactService {
  XmppContacts(this.session);
  final XmppSession session;

  @override
  Stream<List<AccountBookmark>> watchBookmarks() =>
      session.roster.watchConferenceBookmarks().map((bookmarks) {
        final seen = <String>{};
        return [
          for (final b in bookmarks)
            if (seen.add(b.jid))
              AccountBookmark(
                account: session.account,
                roomId: b.jid,
                displayName: b.displayName,
                autoJoin: b.autoJoin,
                remove: () => session.xmpp.retractConferenceBookmark(b.jid),
                open: () async {
                  final nick = b.nick?.trim() ?? '';
                  final name = b.name?.trim() ?? '';
                  await session.db.upsertChat(
                    b.jid,
                    title: name.isEmpty ? null : name,
                    isGroup: true,
                    mucNick: nick.isEmpty
                        ? session.account.userId.split('@').first
                        : nick,
                  );
                },
              ),
        ];
      });

  @override
  Stream<List<AccountContact>> watchContacts() =>
      session.db.watchContacts().map(
        (rows) => [
          for (final row in rows)
            AccountContact(
              account: session.account,
              userId: row.jid,
              name: row.name,
              ref: ChatRef(
                accountId: session.account.id,
                conversationId: row.jid,
              ),
            ),
        ],
      );

  @override
  Stream<List<ContactRequest>> watchRequests() =>
      session.db.watchSubscriptionRequests().map(
        (rows) => [
          for (final row in rows)
            ContactRequest(session.account, row.jid, row.outgoing, row.askedAt),
        ],
      );

  @override
  Stream<List<GroupInvitation>> watchInvitations() =>
      session.db.watchRoomInvitations().map(
        (rows) => [
          for (final row in rows)
            GroupInvitation(
              session.account,
              row.roomJid,
              row.fromJid,
              row.invitedAt,
              suggestedNick: session.account.userId.split('@').first,
            ),
        ],
      );

  @override
  Future<OpenChatResult> startChat(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const OpenChatResult();
    final jid = bareJidOf(trimmed);
    if (jid == null) return const OpenChatResult(invalidAddress: true);

    final existing = await session.db.getChat(jid);
    if (existing != null && existing.isGroup) {
      final chatRef = ChatRef(
        accountId: session.account.id,
        conversationId: jid,
      );
      await session.xmpp.removeFromRosterIfPresent(jid);
      return OpenChatResult(chatKey: chatRef.key, isRoom: true, roomId: jid);
    }

    final xmpp = session.xmpp;
    final online = xmpp.state == ConnectionStatus.connected;
    // Conversations EnterJidDialog: conference.* hosts are channel-shaped.
    // Prefer disco when online; offline, trust the domain hint so we never
    // write a room address into the roster by mistake.
    final isRoom = online
        ? await xmpp.discoSuggestsMuc(jid) || looksLikeChannelJid(jid)
        : looksLikeChannelJid(jid);
    if (isRoom) {
      await xmpp.removeFromRosterIfPresent(jid);
      return OpenChatResult(isRoom: true, roomId: jid);
    }

    await session.db.upsertChat(jid);
    final chatRef = ChatRef(accountId: session.account.id, conversationId: jid);

    bool? contactAdded;
    if (online) {
      final roster = xmpp.connection?.getManagerById<RosterManager>(
        rosterManager,
      );
      final added = await roster?.addToRoster(jid, jid) ?? false;
      contactAdded = added;
      if (added) {
        await xmpp.requestSubscription(JID.fromString(jid));
        await xmpp.subscribePeerPep(JID.fromString(jid));
      }
    }

    return OpenChatResult(chatKey: chatRef.key, contactAdded: contactAdded);
  }

  @override
  Future<String?> openContact(AccountContact row) async {
    final jid = row.userId;
    final name = row.name.trim();
    await session.db.upsertChat(
      jid,
      title: name.isNotEmpty ? name : null,
      isGroup: false,
    );
    final existing = await session.db.getChat(jid);
    if (existing != null && existing.archived) {
      await session.db.setChatFlag(jid, archived: false);
    }
    return row.ref.key;
  }

  @override
  Future<void> declineInvite(GroupInvitation invite) async {
    await session.xmpp.declineRoomInvite(
      roomJid: invite.roomId,
      toInviter: invite.sender,
    );
    await session.db.removeRoomInvitation(invite.roomId);
  }

  @override
  Future<AcceptInviteResult> acceptInvite(
    GroupInvitation invite, {
    required String nick,
  }) async {
    final xmpp = session.xmpp;
    final failure = await xmpp.joinGroupChat(invite.roomId, nick);
    if (failure != null) {
      return AcceptInviteResult.failed('$failure');
    }
    final db = session.db;
    final features = await xmpp.queryRoomFeatures(invite.roomId);
    final encryptable = isPrivateAndNonAnonymous(features);
    await xmpp.refreshRoomMembership(
      invite.roomId,
      privateNonAnonymous: encryptable,
      nonAnonymous: isNonAnonymousRoom(features),
    );
    await db.upsertChat(
      invite.roomId,
      isGroup: true,
      mucNick: nick,
      title: invite.roomId,
      mucPrivateNonAnonymous: encryptable,
    );
    await xmpp.removeFromRosterIfPresent(invite.roomId);
    unawaited(
      xmpp.publishConferenceBookmark(roomJid: invite.roomId, nick: nick),
    );
    await db.removeRoomInvitation(invite.roomId);

    return AcceptInviteResult.joined(
      ChatRef(accountId: session.account.id, conversationId: invite.roomId).key,
    );
  }
}
