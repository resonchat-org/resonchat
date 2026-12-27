// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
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
  RoomInformation? info;
  Completer<void>? membership;
  Future<RoomJoinResult> Function()? pendingJoin;
  @override
  int connectionEpoch = 0;

  @override
  Future<RoomInformation?> joinedRoomInformation(String roomJid) async => info;

  @override
  Future<void> refreshRoomMembership(String roomJid) async {
    await membership?.future;
  }

  @override
  Future<RoomJoinResult> joinGroupChat(
    String roomJid,
    String nick, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final pending = pendingJoin;
    if (pending != null) return pending();
    if (failure == null) joined[roomJid] = nick;
    return (error: failure, info: failure == null ? info : null);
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

class _Muc extends Fake implements MUCManager {
  RoomState? room;
  final discoveries = <Completer<RoomInformation>>[];

  @override
  Future<RoomState?> getRoomState(JID roomJid) async => room;

  @override
  Future<Result<bool, MUCError>> joinRoom(
    JID roomJid,
    String nick, {
    int? maxHistoryStanzas,
  }) async {
    room = RoomState(roomJid: roomJid, nick: nick, joined: true);
    room!.members['online'] = RoomMember(
      'online',
      Affiliation.member,
      Role.participant,
      realJid: JID.fromString('online@example.org'),
    );
    return const Result(true);
  }

  @override
  Future<Result<bool, MUCError>> leaveRoom(JID roomJid) async {
    room = null;
    return const Result(true);
  }

  @override
  Future<Result<RoomInformation, MUCError>> queryRoomInformation(
    JID roomJID,
  ) async {
    final discovery = Completer<RoomInformation>();
    discoveries.add(discovery);
    return Result(await discovery.future);
  }
}

class _Connection extends Fake implements XmppConnection {
  final requests = <String>[];
  final started = Completer<void>();
  var members = Completer<XMLNode?>();

  @override
  Future<XMLNode?> sendStanza(StanzaDetails details) async {
    final query = details.stanza.firstTag('query', xmlns: mucAdminXmlns)!;
    final affiliation =
        query.firstTag('item')!.attributes['affiliation'] as String;
    requests.add(affiliation);
    if (requests.length == 3) started.complete();
    if (affiliation == 'member') return members.future;
    return roster();
  }

  XMLNode roster([String? member]) => Stanza.iq(
    type: 'result',
    children: [
      XMLNode.xmlns(
        tag: 'query',
        xmlns: mucAdminXmlns,
        children: [
          if (member != null)
            XMLNode(
              tag: 'item',
              attributes: {'jid': member, 'affiliation': 'member'},
            ),
        ],
      ),
    ],
  );
}

class _LiveService extends XmppService {
  @override
  final _Muc muc = _Muc();
  @override
  final _Connection connection = _Connection();
}

void main() {
  const jid = 'room@conference.example.org';
  const manual = ConferenceBookmark(jid: jid, nick: 'nick', name: 'Room');
  final auto = manual.copyWith(autoJoin: true);
  late _Service xmpp;
  late AppDatabase db;
  late XmppSession session;

  Stream<String> nicks() => db.watchRoomAccess(jid).map((room) => room.nick);
  RoomInformation policy(List<String> features) => RoomInformation(
    jid: JID.fromString(jid),
    features: features,
    name: 'Team',
  );
  final privateRoom = policy(['muc_membersonly', 'muc_nonanonymous']);

  Future<_LiveService> joinedService() async {
    final service = _LiveService();
    final joining = service.joinGroupChat(jid, 'nick');
    await pumpEventQueue();
    service.muc.discoveries.single.complete(privateRoom);
    expect((await joining).error, isNull);
    return service;
  }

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
    'manual join saves the post-join encryption policy before opening the chat',
    () async {
      xmpp.info = privateRoom;
      expect(await session.rooms.join(jid, nick: 'nick'), isNull);
      expect(await db.watchRoomAccess(jid).first, (
        nick: 'nick',
        encryptable: true,
      ));
      expect((await db.getChat(jid))!.title, 'Team');
    },
  );

  test(
    'autojoin updates the policy even when the nick stays the same',
    () async {
      xmpp.cachedBookmarks = [auto];
      await session.rooms.openBookmark(auto);
      final access = db.watchRoomAccess(jid);
      final observed = expectLater(
        access,
        emitsInOrder([
          (nick: 'nick', encryptable: false),
          (nick: 'nick', encryptable: true),
          (nick: 'nick', encryptable: false),
        ]),
      );
      await access.first;
      xmpp.info = privateRoom;
      await session.rooms.syncBookmarks(onLogin: true);
      expect((await access.first).encryptable, isTrue);
      xmpp.info = null;
      await session.rooms.syncBookmarks(onLogin: true);
      expect((await access.first).encryptable, isTrue);
      xmpp.info = policy(['muc_membersonly', 'muc_semianonymous']);
      await session.rooms.syncBookmarks(onLogin: true);
      await observed;
      xmpp.info = policy(['muc_open', 'muc_nonanonymous']);
      await session.rooms.syncBookmarks(onLogin: true);
      expect((await access.first).encryptable, isFalse);
    },
  );

  test(
    'discovery enables selection while the offline roster is pending',
    () async {
      await session.rooms.openBookmark(auto);
      xmpp.info = privateRoom;
      final roster = xmpp.membership = Completer<void>();
      final refreshed = session.rooms.refreshMembership(
        jid,
        'nick',
        discover: true,
      );
      await db.watchRoomAccess(jid).firstWhere((room) => room.encryptable);
      roster.complete();
      expect(await refreshed, isFalse);
      expect((await db.getChat(jid))!.title, 'Room');
      await db.clearRoomNick(jid);
      xmpp.info = policy(['muc_open']);
      await session.rooms.refreshMembership(jid, 'nick', discover: true);
      expect(await db.watchRoomAccess(jid).first, (
        nick: '',
        encryptable: true,
      ));
    },
  );

  test(
    'a profile refresh updates the stored policy without fetching the roster',
    () async {
      await session.rooms.openBookmark(auto);
      xmpp.membership = Completer<void>();
      xmpp.info = privateRoom;
      expect(await session.rooms.refreshDescription(jid, 'nick'), isEmpty);
      expect((await db.watchRoomAccess(jid).first).encryptable, isTrue);
      xmpp.info = null;
      expect(await session.rooms.refreshDescription(jid, 'nick'), isNull);
      expect((await db.watchRoomAccess(jid).first).encryptable, isTrue);
      xmpp.info = policy(['muc_open', 'muc_nonanonymous']);
      await session.rooms.refreshDescription(jid, 'nick');
      expect((await db.watchRoomAccess(jid).first).encryptable, isFalse);
    },
  );

  test(
    'an old login cannot clear or change the new occupant with the same nick',
    () async {
      xmpp.cachedBookmarks = [auto];
      for (final error in [NicknameTakenError(), null]) {
        final old = Completer<RoomJoinResult>();
        final started = Completer<void>();
        xmpp.pendingJoin = () {
          started.complete();
          return old.future;
        };
        final login = session.rooms.syncBookmarks(onLogin: true);
        await started.future;
        xmpp.connectionEpoch++;
        xmpp.pendingJoin = null;
        xmpp.info = privateRoom;
        await session.rooms.syncBookmarks(onLogin: true);
        old.complete((
          error: error,
          info: error == null ? policy(['muc_open']) : null,
        ));
        await login;
        expect(await db.watchRoomAccess(jid).first, (
          nick: 'nick',
          encryptable: true,
        ));
      }
    },
  );

  test(
    'join discards pre-presence discovery and shares the new IQ with the chat',
    () async {
      final service = _LiveService();
      final early = service.queryRoomInformation(jid);
      final join = service.joinGroupChat(jid, 'nick');
      final chat = service.joinedRoomInformation(jid);
      final targets = service.roomCryptoMembers(jid);
      await pumpEventQueue();
      final discoveries = service.muc.discoveries;
      expect(discoveries, hasLength(2));
      expect(service.connection.requests, isEmpty);
      discoveries.last.complete(privateRoom);
      expect((await join).info, same(privateRoom));
      expect(await chat, same(privateRoom));
      discoveries.first.complete(policy(['muc_open']));
      expect(await early, isNull);
      expect(service.isMembersOnly(jid), isTrue);
      await service.connection.started.future;
      final refresh = service.refreshRoomMembership(jid);
      final picker = service.roomCryptoMembers(jid);
      await pumpEventQueue();
      expect(
        service.connection.requests,
        unorderedEquals(['owner', 'admin', 'member']),
      );
      service.connection.members.complete(
        service.connection.roster('offline@example.org'),
      );
      await refresh;
      for (final members in [
        await targets,
        await picker,
        await service.roomCryptoMembers(jid),
      ]) {
        expect(
          members.map((o) => o.realJid),
          unorderedEquals(['online@example.org', 'offline@example.org']),
        );
      }
      expect(service.connection.requests, hasLength(3));
    },
  );

  test(
    'an incomplete roster blocks encryption and is retried on the next send',
    () async {
      final service = await joinedService();
      final wire = service.connection;
      wire.members.complete(Stanza.iq(type: 'error'));
      final result = await service.resolveGroupchatTrack(
        roomJid: jid,
        requested: Track.standard,
      );
      expect(result.blocked, TrackBlocked.unknownPeers);
      wire.members = Completer<XMLNode?>()..complete(Stanza.iq(type: 'result'));
      expect(await service.roomCryptoMembers(jid), isEmpty);
      wire.members = Completer<XMLNode?>()
        ..complete(wire.roster('offline@example.org'));
      expect(await service.roomCryptoMembers(jid), hasLength(2));
      expect(wire.requests, hasLength(9));
    },
  );

  test('a pending discovery can revoke a previously usable roster', () async {
    final service = await joinedService();
    service.connection.members.complete(
      service.connection.roster('offline@example.org'),
    );
    expect(await service.roomCryptoMembers(jid), hasLength(2));
    final policyChange = service.queryRoomInformation(jid);
    final check = service.resolveGroupchatTrack(
      roomJid: jid,
      requested: Track.standard,
    );
    await pumpEventQueue();
    service.muc.discoveries.last.complete(
      policy(['muc_open', 'muc_nonanonymous']),
    );
    await policyChange;
    expect((await check).canSend, isFalse);
    expect(service.connection.requests, hasLength(3));
  });

  test(
    'leaving invalidates both pending disco and offline recipients',
    () async {
      final service = await joinedService();
      final wire = service.connection;
      final targets = service.roomCryptoMembers(jid);
      await wire.started.future;
      final info = service.queryRoomInformation(jid);
      final duplicate = service.queryRoomInformation(jid);
      expect(service.muc.discoveries, hasLength(2));
      await service.leaveGroupChat(jid);
      wire.members.complete(wire.roster('old@example.org'));
      service.muc.discoveries.last.complete(privateRoom);
      expect(await targets, isEmpty);
      expect(await info, isNull);
      expect(await duplicate, isNull);
      expect(service.isMembersOnly(jid), isFalse);
    },
  );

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
      expect(await nicks().first, isEmpty);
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
      final changes = nicks();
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
      expect(await nicks().first, isEmpty);
      xmpp.failure = null;
      await db.upsertChat(jid, mucPrivateNonAnonymous: true);
      expect(await session.rooms.join(jid), isNull);
      expect((await db.getChat(jid))!.mucPrivateNonAnonymous, isTrue);
      expect(xmpp.joined[jid], 'nick');
      expect(xmpp.conferenceBookmark(jid)!.autoJoin, isTrue);
      await session.rooms.syncBookmarks();
      expect(await nicks().first, 'nick');
      expect(await session.conversations.leaveRoom(jid), isTrue);
      expect(xmpp.conferenceBookmark(jid)!.autoJoin, isFalse);
      await session.rooms.syncBookmarks();
      expect(xmpp.left, [jid]);
      expect(await nicks().first, isEmpty);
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
      expect(await nicks().first, isEmpty);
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
      expect(await nicks().first, isEmpty);
      expect(xmpp.conferenceBookmark(jid)!.autoJoin, isTrue);
      await session.rooms.openBookmark(auto);
      expect(await nicks().first, isEmpty);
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
    expect(await nicks().first, isEmpty);
    xmpp.cachedBookmarks = [auto];
    await session.rooms.syncBookmarks();
    expect(await session.conversations.leaveRoom(jid), isFalse);
    expect(await nicks().first, 'nick');
  });
}
