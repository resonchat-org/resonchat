// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart' show ConferenceBookmark, MUCError;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_create.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class XmppRooms {
  XmppRooms(this.session);
  final XmppSession session;
  ChatRef refFor(String id) =>
      ChatRef(accountId: session.account.id, conversationId: id);

  String _nick(ConferenceBookmark? bookmark) {
    final nick = bookmark?.nick?.trim() ?? '';
    return nick.isEmpty ? session.account.userId.split('@').first : nick;
  }

  /// Opening a bookmark never overrides the current join state.
  Future<void> openBookmark(ConferenceBookmark bookmark) async {
    final createAuto =
        bookmark.autoJoin && await session.db.getChat(bookmark.jid) == null;
    await _storeRoom(bookmark, nick: createAuto ? _nick(bookmark) : null);
  }

  Future<void> _storeRoom(ConferenceBookmark bookmark, {String? nick}) {
    final name = bookmark.name?.trim() ?? '';
    return session.db.upsertChat(
      bookmark.jid,
      isGroup: true,
      title: name.isEmpty ? null : name,
      mucNick: nick,
    );
  }

  /// Keep all bookmarks in Contacts. Only automatic rooms create inbox rows
  /// on login. Later pushes apply changes without replaying every join.
  Future<void> syncBookmarks({bool onLogin = false}) async {
    final xmpp = session.xmpp;
    final bookmarks = xmpp.cachedBookmarks;
    final db = session.db;
    final join = <({String roomJid, String nick})>[];
    final leave = <String>[];
    await db.transaction(() async {
      final previous = {
        for (final b in await session.roster.loadConferenceBookmarks())
          b.jid: b,
      };
      final active = {
        for (final room in await db.groupChatsForJoin()) room.jid,
      };
      await session.roster.saveConferenceBookmarks(bookmarks);
      for (final b in bookmarks) {
        final old = previous.remove(b.jid);
        final wasActive = active.remove(b.jid);
        // A bookmark nick is a preference for the next join. A push cannot
        // rename our live occupant or turn a failed join into a success.
        if (!onLogin && old != null && old.autoJoin == b.autoJoin) {
          if (old.name != b.name &&
              (wasActive || await db.getChat(b.jid) != null)) {
            await _storeRoom(b);
          }
          continue;
        }
        if (b.autoJoin) {
          final nick = _nick(b);
          join.add((roomJid: b.jid, nick: nick));
          await _storeRoom(b, nick: nick);
          if (old?.autoJoin == false) {
            await db.setChatFlag(b.jid, archived: false);
          }
        } else if (wasActive || await db.getChat(b.jid) != null) {
          await _storeRoom(b, nick: '');
          if (wasActive) leave.add(b.jid);
        }
      }
      // Retraction also removes the instruction to join, never the history.
      for (final jid in active) {
        if (onLogin || previous.containsKey(jid)) {
          await db.clearRoomNick(jid);
          leave.add(jid);
        }
      }
    });
    session.changed();
    for (final jid in leave) {
      if (!onLogin || (await xmpp.groupChatState(jid))?.joined == true) {
        await xmpp.leaveGroupChat(jid);
      }
    }
    for (final room in join) {
      final jid = room.roomJid;
      if (xmpp.conferenceBookmark(jid)?.autoJoin != true) continue;
      final error = await xmpp.joinGroupChat(jid, room.nick);
      if (error != null) {
        Logger('XmppRooms').info('rejoin $jid failed: $error');
        await db.clearRoomNick(jid);
      } else if (xmpp.conferenceBookmark(jid)?.autoJoin != true &&
          (await xmpp.groupChatState(jid))?.joined == true) {
        // A newer bookmark can disable the room while presence is in flight.
        await xmpp.leaveGroupChat(jid);
      }
    }
  }

  Future<MUCError?> join(String jid, {String? nick, String? title}) async {
    final xmpp = session.xmpp;
    final bookmark = xmpp.conferenceBookmark(jid);
    final joinNick = nick ?? _nick(bookmark);
    final failure = await xmpp.joinGroupChat(jid, joinNick);
    if (failure != null) return failure;
    final info = await refreshMembership(jid);
    return _save(
      jid,
      joinNick,
      title ?? bookmark?.name,
      encryptable: info?.encryptable,
      requireSync: true,
    );
  }

  /// Failed discovery must not overwrite a known private room's capabilities.
  Future<({String name, bool encryptable})?> refreshMembership(
    String jid,
  ) async {
    final xmpp = session.xmpp;
    final info = await xmpp.queryRoomInformation(jid);
    if (info == null) return null;
    final encryptable = isPrivateAndNonAnonymous(info.features);
    await xmpp.refreshRoomMembership(
      jid,
      privateNonAnonymous: encryptable,
      nonAnonymous: isNonAnonymousRoom(info.features),
    );
    return (name: info.name.trim(), encryptable: encryptable);
  }

  Future<CreateRoomResult> createGroup(String name, List<String> invitees) =>
      _created(
        session.xmpp.createPrivateGroupChat(name: name, inviteeJids: invitees),
      );

  Future<CreateRoomResult> createChannel(String name, String address) =>
      _created(session.xmpp.createPublicChannel(roomJid: address, name: name));

  Future<CreateRoomResult> _created(Future<CreateRoomResult> operation) async {
    final result = await operation;
    if (result.ok) {
      await _save(
        result.roomJid!,
        result.nick,
        result.title,
        encryptable: result.privateNonAnonymous,
      );
    }
    return result;
  }

  Future<String?> suggestAddress() async {
    final host = await session.xmpp.discoverMucServiceHost();
    if (host == null) return null;
    return '${pronounceableRoomLocalpart()}@$host';
  }

  Future<Map<String, String>> invitees() async => {
    for (final row in await session.db.allRosterEntries())
      if (const {'both', 'from', 'to'}.contains(row.subscription))
        row.jid: row.name.trim().isEmpty ? row.jid : row.name.trim(),
  };

  /// Joined MUCs are stored as conversations and bookmarks, never contacts.
  Future<MUCError?> _save(
    String jid,
    String? nick,
    String? name, {
    bool? encryptable,
    bool requireSync = false,
  }) async {
    final saved = await session.xmpp.publishConferenceBookmark(
      roomJid: jid,
      name: name,
      nick: nick,
    );
    if (!saved && requireSync) {
      await session.xmpp.leaveGroupChat(jid);
      return const BookmarkSyncFailed();
    }
    await session.db.upsertChat(
      jid,
      isGroup: true,
      mucNick: nick,
      title: name,
      mucPrivateNonAnonymous: encryptable,
    );
    if (await session.db.rosterEntry(jid) != null) {
      await session.xmpp.removeFromRosterIfPresent(jid);
    }
    return null;
  }
}
