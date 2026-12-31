// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show JID, RosterManager, rosterManager;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_detect.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/roster/contact_note.dart';
import 'package:resonchat/protocols/xmpp/roster/vcard.dart';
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

/// The subset of RFC 6121 subscription state the UI acts on.
class ContactState {
  const ContactState({
    required this.subscription,
    required this.asked,
    this.inRoster = false,
    this.groups = '',
  });

  /// `none`, `to`, `from` or `both`.
  final String subscription;

  /// True when we have asked them and are waiting.
  final bool asked;

  /// A roster row exists. Subscription `none` can still be a contact.
  final bool inRoster;
  final String groups;

  bool get isMutual => subscription == 'both';
  bool get canRequestPresence =>
      !asked && (subscription == 'none' || subscription == 'from');
}

/// Maps roster entries, subscriptions and room invitations to account contacts.
class XmppContacts implements ContactService {
  XmppContacts(this.session);
  final XmppSession session;

  ContactNote note(String id, {required bool connected}) => (
    manager: connected ? session.xmpp.annotations : null,
    cache: session.db.cacheDao,
    peer: id,
  );

  Iterable<String> resources(String id) => session.xmpp.presence
      .resources(id)
      .where((full) => full.startsWith('$id/'))
      .map((full) => full.substring(id.length + 1));

  Future<VCard?> profile(String id) =>
      session.xmpp.fetchVCard(JID.fromString(id));
  Future<Duration?> contactOffset(String id) => session.xmpp.contactOffset(id);
  Future<bool> removeContact(String id) => session.xmpp.removeContact(id);
  Future<bool> requestSubscription(String id) =>
      session.xmpp.requestSubscription(JID.fromString(id));
  Future<void> cancelSubscription(String id) =>
      session.xmpp.cancelSubscription(JID.fromString(id));

  Future<void> answerSubscription(String id, {required bool accept}) async {
    final jid = JID.fromString(id);
    if (accept) {
      await session.xmpp.acceptSubscription(jid);
    } else {
      await session.xmpp.rejectSubscription(jid);
    }
  }

  Stream<bool> watchRosterReady() => session.db.contactsDao.watchRosterReady();

  Stream<ContactState?> watchContactState(String id) {
    final peer = XmppConfig.normalize(id);
    if (peer == session.account.userId) {
      return Stream.value(null);
    }
    // The Contacts tab preserves the server's spelling. A chat can have a
    // different case or include a resource, even for the same roster item.
    return session.db.contactsDao
        .watchContacts()
        .map(
          (rows) => rows
              .where((r) => XmppConfig.normalize(r.jid) == peer)
              .firstOrNull,
        )
        .distinct()
        .map(
          (row) => ContactState(
            subscription: row?.subscription ?? 'none',
            asked: (row?.ask ?? '').isNotEmpty,
            inRoster: row != null,
            groups: row?.groups ?? '',
          ),
        );
  }

  Future<Set<String>> blockedJids() => session.db.contactsDao.blockedJids();
  bool isBlocked(String id) => session.xmpp.blockedJids.contains(id);

  Future<void> syncBlocked() async {
    await mergeServerBlocklist(session.xmpp, session.db);
    await session.refreshBlockedContacts();
  }

  Future<void> setBlocked(String id, bool blocked) async {
    if (blocked) {
      await blockContact(session.xmpp, session.db, id);
    } else {
      await unblockContact(session.xmpp, session.db, id);
    }
    await session.refreshBlockedContacts();
  }

  Future<bool> hasContact(String jid) async =>
      await session.db.contactsDao.rosterEntry(jid) != null;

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
                open: () => session.rooms.openBookmark(b),
              ),
        ];
      });

  @override
  Stream<List<AccountContact>> watchContacts() =>
      session.db.contactsDao.watchContacts().map(
        (rows) => [
          for (final row in rows)
            AccountContact(
              account: session.account,
              userId: row.jid,
              name: row.name,
              mutual: row.subscription == 'both',
              ref: ChatRef(
                accountId: session.account.id,
                conversationId: row.jid,
              ),
            ),
        ],
      );

  @override
  Stream<List<ContactRequest>> watchRequests() =>
      session.db.contactsDao.watchSubscriptionRequests().map(
        (rows) => [
          for (final row in rows)
            ContactRequest(session.account, row.jid, row.outgoing, row.askedAt),
        ],
      );

  @override
  Stream<List<GroupInvitation>> watchInvitations() =>
      session.db.roomsDao.watchRoomInvitations().map(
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

    final existing = await session.db.conversationsDao.getChat(jid);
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

    await session.db.conversationsDao.upsertChat(jid);
    final chatRef = ChatRef(accountId: session.account.id, conversationId: jid);

    bool? contactAdded;
    if (online) {
      final roster = xmpp.connection?.getManagerById<RosterManager>(
        rosterManager,
      );
      final added = await roster?.addToRoster(jid, jid) ?? false;
      contactAdded = added;
      if (added) {
        await requestSubscription(jid);
        await xmpp.subscribePeerPep(JID.fromString(jid));
      }
    }

    return OpenChatResult(chatKey: chatRef.key, contactAdded: contactAdded);
  }

  @override
  Future<String?> openContact(AccountContact row) async {
    final jid = row.userId;
    final name = row.name.trim();
    await session.db.conversationsDao.upsertChat(
      jid,
      title: name.isNotEmpty ? name : null,
      isGroup: false,
    );
    final existing = await session.db.conversationsDao.getChat(jid);
    if (existing != null && existing.archived) {
      await session.db.conversationsDao.setChatFlag(jid, archived: false);
    }
    return row.ref.key;
  }

  @override
  Future<void> declineInvite(GroupInvitation invite) async {
    await session.xmpp.declineRoomInvite(
      roomJid: invite.roomId,
      toInviter: invite.sender,
    );
    await session.db.roomsDao.removeRoomInvitation(invite.roomId);
  }

  @override
  Future<AcceptInviteResult> acceptInvite(
    GroupInvitation invite, {
    required String nick,
  }) async {
    final failure = await session.rooms.join(invite.roomId, nick: nick);
    if (failure != null) return AcceptInviteResult.failed(failure);
    await session.db.roomsDao.removeRoomInvitation(invite.roomId);
    return AcceptInviteResult.joined(session.rooms.refFor(invite.roomId).key);
  }
}
