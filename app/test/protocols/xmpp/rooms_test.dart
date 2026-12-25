// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart' show BookmarkSyncFailed;
import 'package:resonchat/protocols/xmpp/session.dart';

class _Service extends XmppService {
  @override
  List<ConferenceBookmark> cachedBookmarks = [];
  @override
  ConferenceBookmark? conferenceBookmark(String roomJid) =>
      cachedBookmarks.where((b) => b.jid == roomJid).firstOrNull;

  final joined = <String, String>{};
  final left = <String>[];
  MUCError? failure;

  @override
  Future<MUCError?> joinGroupChat(
    String roomJid,
    String nick, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (failure == null) joined[roomJid] = nick;
    return failure;
  }

  bool publishOk = true;

  @override
  Future<bool> publishConferenceBookmark({
    required String roomJid,
    String? name,
    String? nick,
    bool autoJoin = true,
  }) async {
    if (!publishOk) return false;
    final current =
        conferenceBookmark(roomJid) ?? ConferenceBookmark(jid: roomJid);
    cachedBookmarks = [
      ...cachedBookmarks.where((b) => b.jid != roomJid),
      current.copyWith(name: name, nick: nick, autoJoin: autoJoin),
    ];
    return true;
  }

  @override
  Future<void> leaveGroupChat(String roomJid) async {
    joined.remove(roomJid);
    left.add(roomJid);
  }

  @override
  Future<void> disconnect() async {}
}

void main() {
  const jid = 'room@conference.example.org';
  const manual = ConferenceBookmark(jid: jid, nick: 'nick', name: 'Room');
  final auto = manual.copyWith(autoJoin: true);
  late _Service xmpp;
  late AppDatabase db;
  late XmppSession session;

  setUp(() {
    xmpp = _Service();
    db = AppDatabase(NativeDatabase.memory());
    final protocol = XmppProtocol(wakeScheduler: NoopWakeScheduler());
    addTearDown(protocol.dispose);
    session = XmppSession(
      owner: protocol,
      visibility: ConversationVisibility(),
      account: const StoredAccount(
        id: 'a',
        config: XmppConfig('me@example.org', '', null),
      ),
      db: db,
      xmpp: xmpp,
    );
    addTearDown(db.close);
    addTearDown(session.dispose);
  });

  test(
    'fresh login lists only automatic rooms but keeps both bookmarks',
    () async {
      const other = 'other@conference.example.org';
      xmpp.cachedBookmarks = [
        manual,
        const ConferenceBookmark(jid: other, autoJoin: true),
      ];
      await session.rooms.syncBookmarks(onLogin: true);
      expect((await db.watchChats().first).single.jid, other);
      expect((await db.groupChatsForJoin()).single.mucNick, 'me');
      final bookmarks = await session.contacts.watchBookmarks().first;
      expect(bookmarks, hasLength(2));
      await bookmarks.singleWhere((b) => b.roomId == jid).open();
      expect(await db.watchRoomNick(jid).first, isEmpty);
      expect(xmpp.joined, {other: 'me'});
      expect((await db.groupChatsForJoin()).single.jid, other);
    },
  );

  test(
    'turning off autojoin leaves the room and retains the active history',
    () async {
      xmpp.cachedBookmarks = [auto];
      await session.rooms.syncBookmarks(onLogin: true);
      expect(xmpp.joined[jid], 'nick');
      await db.setDraft(jid, 'draft');
      await db.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: jid,
          sender: 'peer',
          body: 'history',
          incoming: true,
        ),
      );
      final changes = db.watchRoomNick(jid);
      final observed = expectLater(changes, emitsInOrder(['nick', '']));
      await changes.first;
      xmpp.cachedBookmarks = [manual];
      await session.rooms.syncBookmarks();
      await observed;
      expect(xmpp.left, [jid]);
      expect((await db.watchChats().first).single.jid, jid);
      expect((await db.watchMessages(jid).first).single.body, 'history');
      expect(await db.draft(jid), 'draft');
      expect(await db.groupChatsForJoin(), isEmpty);
    },
  );

  test(
    'manual join enables autojoin on success and leave disables it',
    () async {
      xmpp.cachedBookmarks = [manual];
      await session.rooms.syncBookmarks(onLogin: true);
      await session.rooms.openBookmark(manual);
      await db.setChatFlag(jid, archived: true);
      await session.conversations.restore(jid);
      expect(xmpp.joined, isEmpty);
      xmpp.failure = NicknameTakenError();
      expect(await session.rooms.join(jid), isA<NicknameTakenError>());
      expect(await db.watchRoomNick(jid).first, isEmpty);
      xmpp.failure = null;
      await db.upsertChat(jid, mucPrivateNonAnonymous: true);
      expect(await session.rooms.join(jid), isNull);
      expect((await db.getChat(jid))!.mucPrivateNonAnonymous, isTrue);
      expect(xmpp.joined[jid], 'nick');
      expect(xmpp.conferenceBookmark(jid)!.autoJoin, isTrue);
      await session.rooms.syncBookmarks();
      expect(await db.watchRoomNick(jid).first, 'nick');
      expect(await session.conversations.leaveRoom(jid), isTrue);
      expect(xmpp.conferenceBookmark(jid)!.autoJoin, isFalse);
      await session.rooms.syncBookmarks();
      expect(xmpp.left, [jid]);
      expect(await db.watchRoomNick(jid).first, isEmpty);
      expect((await db.watchChats().first).single.jid, jid);
    },
  );

  test(
    'remote enable joins without an open page and retraction stops rejoin',
    () async {
      xmpp.cachedBookmarks = [manual];
      await session.rooms.syncBookmarks(onLogin: true);
      xmpp.cachedBookmarks = [auto];
      await session.rooms.syncBookmarks();
      expect(xmpp.joined[jid], 'nick');
      xmpp.cachedBookmarks = [];
      await session.rooms.syncBookmarks();
      expect(xmpp.left, [jid]);
      expect(await db.watchRoomNick(jid).first, isEmpty);
      expect((await db.watchChats().first).single.jid, jid);
    },
  );

  test(
    'failed autojoin stays available for retry without changing the bookmark',
    () async {
      xmpp.cachedBookmarks = [auto];
      xmpp.failure = NicknameTakenError();
      await session.rooms.syncBookmarks(onLogin: true);
      await session.rooms.syncBookmarks();
      expect(await db.watchRoomNick(jid).first, isEmpty);
      expect(xmpp.conferenceBookmark(jid)!.autoJoin, isTrue);
      await session.rooms.openBookmark(auto);
      expect(await db.watchRoomNick(jid).first, isEmpty);
      xmpp.failure = null;
      await session.rooms.syncBookmarks(onLogin: true);
      expect(xmpp.joined[jid], 'nick');
    },
  );

  test(
    'bookmark changes update the title but keep the live occupant nick',
    () async {
      xmpp.cachedBookmarks = [auto];
      await session.rooms.syncBookmarks(onLogin: true);
      xmpp.cachedBookmarks = [auto.copyWith(name: 'Updated', nick: 'other')];
      await session.rooms.syncBookmarks();
      final room = (await db.getChat(jid))!;
      expect(room.title, 'Updated');
      expect(room.mucNick, 'nick');
      expect(xmpp.joined[jid], 'nick');
      await session.rooms.syncBookmarks(onLogin: true);
      expect(xmpp.joined[jid], 'other');
    },
  );

  test('failed publish keeps the previous autojoin setting', () async {
    xmpp.cachedBookmarks = [manual];
    await session.rooms.syncBookmarks(onLogin: true);
    await session.rooms.openBookmark(manual);
    xmpp.publishOk = false;
    expect(await session.rooms.join(jid), isA<BookmarkSyncFailed>());
    expect(xmpp.joined, isEmpty);
    expect(await db.watchRoomNick(jid).first, isEmpty);
    xmpp.cachedBookmarks = [auto];
    await session.rooms.syncBookmarks();
    expect(await session.conversations.leaveRoom(jid), isFalse);
    expect(await db.watchRoomNick(jid).first, 'nick');
  });
}
