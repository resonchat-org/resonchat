// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart'
    show
        ConferenceBookmark,
        MUCError,
        MUCJoinError,
        RoomInformation,
        RoomNotJoinedError;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/room_address.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/muc/channel_discovery.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_create.dart';
import 'package:resonchat/protocols/xmpp/muc/room_lifecycle.dart'
    show RoomJoinResult;
import 'package:resonchat/protocols/xmpp/session.dart';

enum DestroyRoomResult { failed, syncFailed, destroyed }

class XmppRooms {
  XmppRooms(this.session);
  final XmppSession session;

  ChannelDiscoveryService openDirectory() =>
      ChannelDiscoveryService(xmpp: session.xmpp);

  Stream<GroupChat?> watchRoom(String jid) =>
      session.xmpp.membership.occupants(jid);
  String? topic(String id, {required String nick}) =>
      session.xmpp.membership.localChat(id, nick: nick)?.subject;

  Future<String?> description(String jid) =>
      session.db.roomsDao.roomDescription(jid);

  Future<bool> setName(String jid, String name) async {
    if (!await session.xmpp.setRoomName(jid, name)) return false;
    await session.db.conversationsDao.upsertChat(
      jid,
      isGroup: true,
      title: name.isEmpty ? jid : name,
    );
    return true;
  }

  Future<bool> setDescription(String jid, String description) async {
    if (!await session.xmpp.setRoomDescription(jid, description)) return false;
    await session.db.roomsDao.saveRoomDescription(jid, description);
    return true;
  }

  Future<void> setTopic(String jid, String topic) =>
      session.xmpp.setGroupChatSubject(jid, topic);

  ChatRef refFor(String id) =>
      ChatRef(accountId: session.account.id, conversationId: id);

  String _nick(ConferenceBookmark? bookmark) {
    final nick = bookmark?.nick?.trim() ?? '';
    return nick.isEmpty ? session.account.userId.split('@').first : nick;
  }

  Future<DestroyRoomResult> destroy(String jid) async {
    if (!await session.xmpp.destroyRoom(jid)) return DestroyRoomResult.failed;
    await session.db.roomsDao.markRoomDestroyed(jid);
    if (!await session.xmpp.retractConferenceBookmark(jid)) {
      return DestroyRoomResult.syncFailed;
    }
    final result = await session.db.conversationsDao.deleteChat(jid);
    await mediaStore.deletePaths(result.paths);
    return DestroyRoomResult.destroyed;
  }

  /// Opening a bookmark never overrides the current join state.
  Future<void> openBookmark(ConferenceBookmark bookmark) async {
    final createAuto =
        bookmark.autoJoin &&
        !await session.db.roomsDao.roomDestroyed(bookmark.jid) &&
        await session.db.conversationsDao.getChat(bookmark.jid) == null;
    await _storeRoom(bookmark, nick: createAuto ? _nick(bookmark) : null);
  }

  Future<void> _storeRoom(ConferenceBookmark bookmark, {String? nick}) {
    final name = bookmark.name?.trim() ?? '';
    return session.messages.syncChat(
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
    final epoch = xmpp.connectionEpoch;
    final bookmarks = xmpp.cachedBookmarks;
    final db = session.db;
    final join = <({String roomJid, String nick})>[];
    final leave = <String>[];
    await db.transaction(() async {
      final destroyed = await db.roomsDao.destroyedRooms();
      final previous = {
        for (final b in await session.roster.loadConferenceBookmarks())
          b.jid: b,
      };
      final active = {
        for (final room in await db.conversationsDao.groupChatsForJoin())
          room.jid,
      };
      await session.roster.saveConferenceBookmarks(bookmarks);
      for (final b in bookmarks) {
        final old = previous.remove(b.jid);
        final wasActive = active.remove(b.jid);
        if (destroyed.contains(b.jid)) continue;
        // A bookmark nick is a preference for the next join. A push cannot
        // rename our live occupant or turn a failed join into a success.
        if (!onLogin && old != null && old.autoJoin == b.autoJoin) {
          if (old.name != b.name &&
              (wasActive || await db.conversationsDao.getChat(b.jid) != null)) {
            await _storeRoom(b);
          }
          continue;
        }
        if (b.autoJoin) {
          final nick = _nick(b);
          join.add((roomJid: b.jid, nick: nick));
          await _storeRoom(b, nick: nick);
          if (old?.autoJoin == false) {
            await db.conversationsDao.setChatFlag(b.jid, archived: false);
          }
        } else if (wasActive ||
            await db.conversationsDao.getChat(b.jid) != null) {
          await _storeRoom(b, nick: '');
          if (wasActive) leave.add(b.jid);
        }
      }
      for (final jid in previous.keys.where(destroyed.contains)) {
        await db.conversationsDao.setChatFlag(jid, archived: true);
      }
      // Retraction also removes the instruction to join, never the history.
      for (final jid in active) {
        if (onLogin || previous.containsKey(jid)) {
          await db.conversationsDao.clearRoomNick(jid);
          leave.add(jid);
        }
      }
    });
    _rejoinFailures.removeWhere(
      (jid, _) => xmpp.conferenceBookmark(jid)?.autoJoin != true,
    );
    session.changed();
    for (final jid in leave) {
      if (epoch != xmpp.connectionEpoch) return;
      if (!onLogin || (await xmpp.groupChatState(jid))?.joined == true) {
        await xmpp.leaveGroupChat(jid);
      }
    }
    for (final room in join) {
      if (epoch != xmpp.connectionEpoch) return;
      await _rejoin(room.roomJid, room.nick);
    }
  }

  /// Stream management preserves server occupancy, but each new connection
  /// has a fresh MUC manager. Restore only previously active autojoin rooms.
  Future<void> resumeRooms() async {
    final epoch = session.xmpp.connectionEpoch;
    final rooms = await session.db.conversationsDao.groupChatsForJoin();
    if (epoch != session.xmpp.connectionEpoch) return;
    await Future.wait([
      for (final room in rooms) _rejoin(room.jid, room.mucNick, resume: true),
    ]);
  }

  // Show background failures only in the affected room, until the next attempt.
  final _rejoinFailures = <String, MUCError>{};
  MUCError? rejoinFailure(String jid) => _rejoinFailures[jid];

  // A transport exception must not abort the remaining bookmark joins.
  Future<RoomJoinResult> _join(
    String jid,
    String nick, {
    bool resume = false,
  }) async {
    try {
      return await session.xmpp.joinGroupChat(jid, nick, resume: resume);
    } on MUCJoinError catch (error) {
      return (error: error, info: null);
    } on Exception catch (error) {
      Logger('XmppRooms').fine('join transport failed: ${error.runtimeType}');
      return (error: MucServiceUnresponsive(jid), info: null);
    }
  }

  Future<void> _rejoin(String jid, String nick, {bool resume = false}) async {
    final xmpp = session.xmpp;
    if (xmpp.conferenceBookmark(jid)?.autoJoin != true) return;
    final epoch = xmpp.connectionEpoch;
    final (:error, :info) = await _join(jid, nick, resume: resume);
    // A previous socket can time out after a successful rejoin with the same nick.
    if (epoch != xmpp.connectionEpoch || error is RoomNotJoinedError) return;
    _rejoinFailures.remove(jid);
    if (error != null) {
      Logger('XmppRooms').info('rejoin failed: ${error.runtimeType}');
      // On resume, silence is not proof that the server dropped our occupancy.
      if (resume && error is! MUCJoinError) return;
      if (xmpp.conferenceBookmark(jid)?.autoJoin != true) return;
      _rejoinFailures[jid] = error;
      await session.db.conversationsDao.clearRoomNick(jid, expectedNick: nick);
    } else if (xmpp.conferenceBookmark(jid)?.autoJoin != true) {
      if ((await xmpp.groupChatState(jid))?.joined == true) {
        await xmpp.leaveGroupChat(jid);
      }
    } else if (info != null) {
      await session.db.conversationsDao.updateRoomEncryption(
        jid,
        nick,
        isPrivateAndNonAnonymous(info.features),
      );
    }
  }

  Future<MUCError?> join(String jid, {String? nick, String? title}) async {
    final xmpp = session.xmpp;
    final epoch = xmpp.connectionEpoch;
    final bookmark = xmpp.conferenceBookmark(jid);
    final joinNick = nick ?? _nick(bookmark);
    final (:error, :info) = await _join(jid, joinNick);
    if (epoch != xmpp.connectionEpoch) return RoomNotJoinedError();
    _rejoinFailures.remove(jid);
    if (error != null) return error;
    final name = info?.name.trim() ?? '';
    return _save(
      jid,
      joinNick,
      title ?? bookmark?.name ?? (name.isEmpty ? null : name),
      encryptable: info == null
          ? null
          : isPrivateAndNonAnonymous(info.features),
      requireSync: true,
    );
  }

  /// Chat, room settings and the profile all learn the same room policy from
  /// disco. Never overwrite it from an outsider's view of a room.
  Future<RoomInformation?> _refreshPolicy(String jid, String nick) async {
    final xmpp = session.xmpp;
    final epoch = xmpp.connectionEpoch;
    final info = await xmpp.joinedRoomInformation(jid);
    if (info == null || epoch != xmpp.connectionEpoch) return null;
    await session.db.conversationsDao.updateRoomEncryption(
      jid,
      nick,
      isPrivateAndNonAnonymous(info.features),
    );
    return info;
  }

  /// The profile needs the description and the latest encryption eligibility.
  Future<String?> refreshDescription(String jid, String nick) async {
    final cached = await description(jid);
    final info = nick.isEmpty
        ? await session.xmpp.queryRoomInformation(jid)
        : await _refreshPolicy(jid, nick);
    if (info == null) return null;
    if (nick.isNotEmpty) {
      unawaited(session.xmpp.membership.refresh(jid, force: false));
    }
    final value = info.description?.trim() ?? '';
    return session.db.transaction(() async {
      if (await description(jid) != cached) return null;
      await session.db.roomsDao.saveRoomDescription(jid, value);
      return value;
    });
  }

  /// Persist the policy before waiting for offline members. Failed discovery
  /// leaves the previous policy intact. Return whether we filled in the title.
  Future<bool> refreshMembership(
    String jid,
    String nick, {
    required bool discover,
  }) async {
    final xmpp = session.xmpp;
    final epoch = xmpp.connectionEpoch;
    var titleChanged = false;
    if (discover) {
      final info = await _refreshPolicy(jid, nick);
      final name = info?.name.trim() ?? '';
      if (name.isNotEmpty) {
        titleChanged = await session.db.conversationsDao.fillRoomTitle(
          jid,
          nick,
          name,
        );
      }
    }
    if (epoch != xmpp.connectionEpoch) return false;
    await xmpp.membership.refresh(jid, force: discover);
    return titleChanged;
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
    for (final row in await session.db.contactsDao.allRosterEntries())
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
    final epoch = session.xmpp.connectionEpoch;
    final saved = await session.xmpp.publishConferenceBookmark(
      roomJid: jid,
      name: name,
      nick: nick,
    );
    if (epoch != session.xmpp.connectionEpoch) return RoomNotJoinedError();
    if (!saved && requireSync) {
      await session.xmpp.leaveGroupChat(jid);
      return const BookmarkSyncFailed();
    }
    await session.db.roomsDao.clearRoomDestroyed(jid);
    await session.db.conversationsDao.upsertChat(
      jid,
      isGroup: true,
      mucNick: nick,
      title: name,
      mucPrivateNonAnonymous: encryptable,
    );
    if (await session.db.contactsDao.rosterEntry(jid) != null) {
      await session.xmpp.removeFromRosterIfPresent(jid);
    }
    return null;
  }
}
