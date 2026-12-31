// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart'
    show
        BookmarkSyncFailed,
        GroupChat,
        MucServiceUnresponsive,
        Occupant,
        encodeRoomMembers;
import 'package:resonchat/protocols/xmpp/muc/room_lifecycle.dart';
import 'package:resonchat/protocols/xmpp/rooms.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class _Service extends XmppService {
  @override
  List<ConferenceBookmark> cachedBookmarks = [];
  @override
  ConferenceBookmark? conferenceBookmark(String roomJid) =>
      cachedBookmarks.where((b) => b.jid == roomJid).firstOrNull;

  final joined = <String, String>{};
  final resumed = <String>{};
  final left = <String>[];
  MUCError? failure;
  RoomInformation? info;
  Completer<void>? pendingRoster;
  Future<RoomJoinResult> Function()? pendingJoin;
  @override
  int connectionEpoch = 0;

  @override
  Future<RoomInformation?> joinedRoomInformation(String roomJid) async => info;

  @override
  Future<RoomState?> groupChatState(String roomJid) async {
    await pendingRoster?.future;
    return null;
  }

  @override
  Future<RoomJoinResult> joinGroupChat(
    String roomJid,
    String nick, {
    Duration timeout = const Duration(seconds: 20),
    bool resume = false,
    bool creating = false,
  }) async {
    if (resume) resumed.add(roomJid);
    final pending = pendingJoin;
    if (pending != null) return pending();
    if (failure == null) joined[roomJid] = nick;
    return (error: failure, info: failure == null ? info : null);
  }

  bool destroyOk = true;
  bool retractOk = true;
  final retracted = <String>[];
  @override
  Future<bool> destroyRoom(String roomJid) async => destroyOk;
  @override
  Future<bool> retractConferenceBookmark(String roomJid) async {
    retracted.add(roomJid);
    if (retractOk) cachedBookmarks.removeWhere((b) => b.jid == roomJid);
    return retractOk;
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

class _Creator extends _Service {
  @override
  String get myJid => 'me@example.org';
  @override
  Future<String?> discoverMucServiceHost() async => 'conference.example.org';
  bool created = true;
  @override
  Future<RoomState?> groupChatState(String roomJid) async =>
      joined.containsKey(roomJid)
      ? (RoomState(roomJid: JID.fromString(roomJid), joined: true)
          ..created = created)
      : null;
  final invited = <String>[];
  bool accepts = true;
  MUCRequestException? configFailure;
  String? rejectedInvite;
  List<String> features = const [
    'muc_hidden',
    'muc_membersonly',
    'muc_nonanonymous',
  ];
  Map<String?, String> submitted = {};
  @override
  Future<DataForm?> fetchRoomConfigForm(String roomJid, {String? lang}) async =>
      DataForm(
        type: 'form',
        instructions: const [],
        reported: const [],
        items: const [],
        fields: [
          for (final key in [
            'FORM_TYPE',
            'muc#roomconfig_membersonly',
            'muc#roomconfig_publicroom',
            'muc#roomconfig_whois',
          ])
            DataFormField(
              varAttr: key,
              type: key == 'FORM_TYPE' ? 'hidden' : null,
              values: const ['original'],
              options: const [],
              isRequired: false,
            ),
          const DataFormField(
            type: 'fixed',
            values: [],
            options: [],
            isRequired: false,
          ),
        ],
      );
  @override
  Future<bool> submitRoomConfigForm(String roomJid, DataForm form) async {
    if (configFailure case final failure?) throw failure;
    submitted = {for (final f in form.fields) f.varAttr: f.values.single};
    return accepts;
  }

  @override
  Future<List<String>> queryRoomFeatures(String roomJid) async => features;
  @override
  Future<bool> inviteToRoom(String roomJid, String inviteeBareJid) async {
    if (inviteeBareJid == rejectedInvite) {
      throw MUCRequestException('forbidden');
    }
    invited.add(inviteeBareJid);
    return true;
  }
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
    bool resume = false,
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
  @override
  T? getManagerById<T extends XmppManagerBase>(String id) => null;

  final requests = <String>[];
  final started = Completer<void>();
  var members = Completer<XMLNode?>();
  bool denyOwners = false;
  XMLNode? rejection;

  @override
  Future<XMLNode?> sendStanza(StanzaDetails details) async {
    if (rejection != null) return rejection;
    final query = details.stanza.firstTag('query', xmlns: mucAdminXmlns)!;
    final affiliation =
        query.firstTag('item')!.attributes['affiliation'] as String;
    requests.add(affiliation);
    if (requests.length == 3) started.complete();
    if (affiliation == 'owner' && denyOwners) return Stanza.iq(type: 'error');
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
  late AccountDatabase db;
  late XmppSession session;

  Stream<String> nicks() =>
      db.conversationsDao.watchRoomAccess(jid).map((room) => room.nick);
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
    db = AccountDatabase(NativeDatabase.memory());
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

  test('group and channel submit only advertised fields and verify distinct policies', () async {
    final creator = _Creator();
    final group = await creator.createPrivateGroupChat(inviteeJids: ['a@test']);
    expect(group.ok, isTrue);
    expect(group.privateNonAnonymous, isTrue);
    expect(creator.invited, ['a@test']);
    expect(creator.submitted, {
      'FORM_TYPE': 'original',
      'muc#roomconfig_membersonly': '1',
      'muc#roomconfig_publicroom': '0',
      'muc#roomconfig_whois': 'anyone',
    });
    creator.features = ['muc_public', 'muc_open', 'muc_semianonymous'];
    final channel = await creator.createPublicChannel(roomJid: jid);
    expect(channel.ok, isTrue);
    expect(channel.title, jid);
    expect(channel.privateNonAnonymous, isFalse);
    expect(creator.submitted, {
      'FORM_TYPE': 'original',
      'muc#roomconfig_membersonly': '0',
      'muc#roomconfig_publicroom': '1',
      'muc#roomconfig_whois': 'moderators',
    });
  });

  test('creating a channel cannot reconfigure an existing room', () async {
    final creator = _Creator()..created = false;
    expect((await creator.createPublicChannel(roomJid: jid)).ok, isFalse);
    expect(creator.submitted, isEmpty);
    expect(creator.joined, isEmpty);
    creator.joined[jid] = 'me';
    expect((await creator.createPublicChannel(roomJid: jid)).ok, isFalse);
    expect(creator.joined[jid], 'me');
  });

  test('room management keeps server refusals separate from bans', () async {
    final service = _LiveService();
    service.connection.rejection = Stanza.iq(
      type: 'error',
      children: [
        XMLNode(
          tag: 'error',
          children: [
            XMLNode.xmlns(tag: 'forbidden', xmlns: fullStanzaXmlns),
            XMLNode.xmlns(
              tag: 'text',
              xmlns: fullStanzaXmlns,
              text: 'Owners only',
            ),
          ],
        ),
      ],
    );
    await expectLater(
      service.destroyRoom(jid),
      throwsA(
        isA<MUCRequestException>()
            .having((e) => e.condition, 'condition', 'forbidden')
            .having((e) => e.text, 'text', 'Owners only'),
      ),
    );
  });

  test('a configuration refusal cleans up and preserves its reason', () async {
    final creator = _Creator()
      ..configFailure = MUCRequestException('forbidden');
    final result = await creator.createPrivateGroupChat(
      inviteeJids: ['a@test'],
    );
    expect(result.error, same(creator.configFailure));
    expect(creator.left, hasLength(1));
    expect(creator.invited, isEmpty);
  });

  test(
    'an invitation refusal does not undo creation or skip later invites',
    () async {
      final creator = _Creator()..rejectedInvite = 'a@test';
      final result = await creator.createPrivateGroupChat(
        inviteeJids: ['a@test', 'b@test'],
      );
      expect(result.ok, isTrue);
      expect(result.inviteFailure?.reason, isA<MUCRequestException>());
      expect(creator.invited, ['b@test']);
    },
  );

  test('rejected or ineffective configuration never invites', () async {
    final creator = _Creator()..accepts = false;
    for (final policy in [
      null,
      <String>[],
      ['muc_membersonly', 'muc_nonanonymous'],
      ['muc_public', 'muc_membersonly', 'muc_nonanonymous'],
      ['muc_open', 'muc_semianonymous'],
    ]) {
      if (policy != null) {
        creator.accepts = true;
        creator.features = policy;
      }
      expect(
        (await creator.createPrivateGroupChat(inviteeJids: ['a@test'])).ok,
        isFalse,
      );
      expect(creator.invited, isEmpty);
      expect(creator.joined, isEmpty);
    }
  });

  test('destroy retracts the bookmark only after server success', () async {
    xmpp.cachedBookmarks = [auto];
    await db.conversationsDao.upsertChat(jid, isGroup: true, mucNick: 'me');
    xmpp.destroyOk = false;
    expect(await session.rooms.destroy(jid), DestroyRoomResult.failed);
    expect(xmpp.retracted, isEmpty);
    expect((await db.conversationsDao.getChat(jid))!.mucNick, 'me');
    xmpp.destroyOk = true;
    expect(await session.rooms.destroy(jid), DestroyRoomResult.destroyed);
    expect(xmpp.retracted, [jid]);
    expect(await db.conversationsDao.getChat(jid), isNull);
  });

  test(
    'failed retraction blocks automatic recreation and permits retry',
    () async {
      xmpp.cachedBookmarks = [auto];
      xmpp.retractOk = false;
      await db.conversationsDao.upsertChat(jid, isGroup: true, mucNick: 'me');
      expect(await session.rooms.destroy(jid), DestroyRoomResult.syncFailed);
      await session.rooms.syncBookmarks(onLogin: true);
      expect(xmpp.joined, isEmpty);
      xmpp.retractOk = true;
      expect(await session.conversations.leaveRoom(jid), isTrue);
      expect(xmpp.retracted, [jid, jid]);
    },
  );

  test('remote destruction keeps history and retracts on archive', () async {
    xmpp.cachedBookmarks = [auto];
    await db.conversationsDao.upsertChat(jid, isGroup: true, mucNick: 'me');
    await db.roomsDao.recordRoomActivity(jid, [
      RoomActivity(RoomActivityKind.destroyed, DateTime.now()),
    ]);
    await session.rooms.syncBookmarks(onLogin: true);
    expect(xmpp.joined, isEmpty);
    expect(xmpp.retracted, isEmpty);
    expect((await db.conversationsDao.getChat(jid))!.mucNick, isEmpty);
    await session.conversations.archive(jid);
    expect(xmpp.retracted, [jid]);
    expect((await db.conversationsDao.getChat(jid))!.archived, isTrue);
  });

  test(
    'stream resume restores active bookmarks with their actual nick',
    () async {
      const inactive = ConferenceBookmark(
        jid: 'inactive@conference.example.org',
        autoJoin: true,
      );
      const disabled = ConferenceBookmark(jid: 'manual@conference.example.org');
      xmpp.cachedBookmarks = [auto, inactive, disabled];
      xmpp.info = privateRoom;
      await db.conversationsDao.upsertChat(
        jid,
        isGroup: true,
        mucNick: 'actual',
      );
      await db.conversationsDao.upsertChat(
        disabled.jid,
        isGroup: true,
        mucNick: 'old',
      );
      await db.conversationsDao.upsertChat(
        inactive.jid,
        isGroup: true,
        mucNick: '',
      );
      await session.rooms.resumeRooms();
      expect(xmpp.resumed, {jid});
      expect(xmpp.joined, {jid: 'actual'});
      expect(await db.conversationsDao.watchRoomAccess(jid).first, (
        nick: 'actual',
        encryptable: true,
      ));
    },
  );

  for (final admin in [Affiliation.admin, Affiliation.owner]) {
    test(
      'public channel shows offline members for ${admin.value} even without disco',
      () async {
        final service = _LiveService();
        final wire = service.connection;
        service.muc.room = RoomState(
          roomJid: JID.fromString(jid),
          joined: true,
          nick: 'me',
        )..affiliation = admin;
        wire.members.complete(wire.roster('offline@example.org'));
        await service.membership.refresh(jid);
        expect(
          (await service.membership.displayMembers(jid)).single.realJid,
          'offline@example.org',
        );
        expect(await service.roomCryptoMembers(jid), isEmpty);
      },
    );
  }

  test('channel uses authorized results for display only, then drops them on demotion', () async {
    final service = _LiveService();
    final wire = service.connection..denyOwners = true;
    final joining = service.joinGroupChat(jid, 'me');
    await pumpEventQueue();
    service.muc.room!.affiliation = Affiliation.admin;
    service.muc.discoveries.single.complete(
      policy(['muc_semianonymous', 'muc_public', 'muc_open']),
    );
    wire.members.complete(wire.roster('offline@example.org'));
    await joining;
    await pumpEventQueue();
    expect(
      (await service.membership.displayMembers(jid)).map((o) => o.nick),
      contains('offline'),
    );
    expect(service.membership.savedMembers(jid), isEmpty);
    expect(await service.roomCryptoMembers(jid), isEmpty);
    wire.denyOwners = false;
    await service.membership.refresh(jid, force: false);
    expect(
      service.membership.savedMembers(jid).map((o) => o.nick),
      contains('offline'),
    );
    service.muc.room!.affiliation = Affiliation.member;
    await service.membership.refresh(jid);
    expect((await service.membership.displayMembers(jid)).map((o) => o.nick), [
      'online',
    ]);
    expect(wire.requests, hasLength(6));
  });

  test(
    'a failed roster write retries without another membership query',
    () async {
      final service = await joinedService();
      var writes = 0;
      service.membership.onRoster = (chat) async {
        if (++writes == 1) throw StateError('storage full');
      };
      service.connection.members.complete(
        service.connection.roster('offline@example.org'),
      );
      await pumpEventQueue();
      expect(service.membership.savedMembers(jid), hasLength(2));
      await service.membership.refresh(jid, force: false);
      await service.membership.refresh(jid, force: false);
      expect(writes, 2);
      expect(service.connection.requests, hasLength(3));
    },
  );

  test(
    'join publishes permissions before the complete roster replaces the cache',
    () async {
      final service = _LiveService();
      final updates = <GroupChat>[];
      final saved = <GroupChat>[];
      final sub = service.membership.occupants(jid).listen((chat) {
        if (chat != null) updates.add(chat);
      });
      addTearDown(sub.cancel);
      service.membership.onRoster = (chat) async => saved.add(chat);
      final old = [
        for (final nick in ['a', 'b', 'c'])
          Occupant(
            nick: nick,
            affiliation: 'member',
            role: 'none',
            realJid: '$nick@example.org',
          ),
      ];
      service.membership.restore({jid: encodeRoomMembers(old)});
      final joining = service.joinGroupChat(jid, 'nick');
      await pumpEventQueue();
      service.muc.room!.role = Role.moderator;
      expect(await service.membership.displayMembers(jid), old);
      service.muc.discoveries.single.complete(privateRoom);
      await joining;
      await service.connection.started.future;
      await pumpEventQueue();
      expect(updates.last.capabilities?.canInvite, isTrue);
      expect(updates.last.occupants, old);
      expect(saved, isEmpty);
      service.connection.members.complete(Stanza.iq(type: 'error'));
      await pumpEventQueue();
      expect(await service.membership.displayMembers(jid), old);
      expect(saved, isEmpty);
      service.connection.members = Completer<XMLNode?>()
        ..complete(service.connection.roster('offline@example.org'));
      await service.membership.refresh(jid);
      await pumpEventQueue();
      expect(
        updates.last.occupants.map((m) => m.realJid),
        unorderedEquals(['online@example.org', 'offline@example.org']),
      );
      expect(service.membership.savedMembers(jid), updates.last.occupants);
      expect(saved.single.occupants, updates.last.occupants);
      await service.leaveGroupChat(jid);
      await pumpEventQueue();
      expect(updates.last.joined, isFalse);
      expect(updates.last.capabilities, isNull);
      expect(updates.last.occupants, saved.single.occupants);
      expect(await service.roomCryptoMembers(jid), isEmpty);
    },
  );

  test(
    'manual join saves the post-join encryption policy before opening the chat',
    () async {
      xmpp.info = privateRoom;
      expect(await session.rooms.join(jid, nick: 'nick'), isNull);
      expect(await db.conversationsDao.watchRoomAccess(jid).first, (
        nick: 'nick',
        encryptable: true,
      ));
      expect((await db.conversationsDao.getChat(jid))!.title, 'Team');
    },
  );

  test(
    'autojoin updates the policy even when the nick stays the same',
    () async {
      xmpp.cachedBookmarks = [auto];
      await session.rooms.openBookmark(auto);
      final access = db.conversationsDao.watchRoomAccess(jid);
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
      final roster = xmpp.pendingRoster = Completer<void>();
      final refreshed = session.rooms.refreshMembership(
        jid,
        'nick',
        discover: true,
      );
      await db.conversationsDao
          .watchRoomAccess(jid)
          .firstWhere((room) => room.encryptable);
      roster.complete();
      expect(await refreshed, isFalse);
      expect((await db.conversationsDao.getChat(jid))!.title, 'Room');
      await db.conversationsDao.clearRoomNick(jid);
      xmpp.info = policy(['muc_open']);
      await session.rooms.refreshMembership(jid, 'nick', discover: true);
      expect(await db.conversationsDao.watchRoomAccess(jid).first, (
        nick: '',
        encryptable: true,
      ));
    },
  );

  test('a profile refresh updates the stored policy without waiting for the roster', () async {
    await session.rooms.openBookmark(auto);
    xmpp.pendingRoster = Completer<void>();
    xmpp.info = privateRoom;
    expect(await session.rooms.refreshDescription(jid, 'nick'), isEmpty);
    expect(
      (await db.conversationsDao.watchRoomAccess(jid).first).encryptable,
      isTrue,
    );
    xmpp.info = null;
    expect(await session.rooms.refreshDescription(jid, 'nick'), isNull);
    expect(
      (await db.conversationsDao.watchRoomAccess(jid).first).encryptable,
      isTrue,
    );
    xmpp.info = policy(['muc_open', 'muc_nonanonymous']);
    await session.rooms.refreshDescription(jid, 'nick');
    expect(
      (await db.conversationsDao.watchRoomAccess(jid).first).encryptable,
      isFalse,
    );
  });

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
        expect(await db.conversationsDao.watchRoomAccess(jid).first, (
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
      expect(service.membership.isMembersOnly(jid), isTrue);
      await service.connection.started.future;
      final refresh = service.membership.refresh(jid);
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
        requested: Track.omemo,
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
      requested: Track.omemo,
    );
    await pumpEventQueue();
    service.muc.discoveries.last.complete(
      policy(['muc_open', 'muc_nonanonymous']),
    );
    await policyChange;
    expect((await check).canSend, isFalse);
    expect(service.connection.requests, hasLength(3));
  });

  test('a disconnected join cannot overwrite the next room policy', () async {
    final service = _LiveService();
    final pending = service.joinGroupChat(jid, 'nick');
    await pumpEventQueue();
    final first = service.muc.discoveries.single;
    await service.disconnect();
    final current = service.joinGroupChat(jid, 'nick');
    await pumpEventQueue();
    final latest = policy(['muc_open', stableIdXmlns]);
    service.muc.discoveries.last.complete(latest);
    expect((await current).info, same(latest));
    first.complete(privateRoom);
    expect((await pending).error, isA<RoomNotJoinedError>());
    expect(service.membership.isMembersOnly(jid), isFalse);
    expect(service.roomStableIds[jid], isTrue);
    await service.disconnect();
    expect(service.roomStableIds, isEmpty);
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
      expect(service.membership.isMembersOnly(jid), isFalse);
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
      expect((await db.conversationsDao.watchChats().first).single.jid, other);
      expect(
        (await db.conversationsDao.groupChatsForJoin()).single.mucNick,
        'me',
      );
      final bookmarks = await session.contacts.watchBookmarks().first;
      expect(bookmarks, hasLength(2));
      await bookmarks.singleWhere((b) => b.roomId == jid).open();
      expect(await nicks().first, isEmpty);
      expect(xmpp.joined, {other: 'me'});
      expect((await db.conversationsDao.groupChatsForJoin()).single.jid, other);
    },
  );

  test(
    'turning off autojoin leaves the room and retains the active history',
    () async {
      xmpp.cachedBookmarks = [auto];
      await session.rooms.syncBookmarks(onLogin: true);
      expect(xmpp.joined[jid], 'nick');
      await db.draftsDao.setDraft(jid, 'draft');
      await db.messagesDao.insertMessageRow(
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
      expect((await db.conversationsDao.watchChats().first).single.jid, jid);
      expect(
        (await db.messagesDao.watchMessages(jid).first).single.body,
        'history',
      );
      expect(await db.draftsDao.draft(jid), 'draft');
      expect(await db.conversationsDao.groupChatsForJoin(), isEmpty);
    },
  );

  test(
    'manual join enables autojoin on success and leave disables it',
    () async {
      xmpp.cachedBookmarks = [manual];
      await session.rooms.syncBookmarks(onLogin: true);
      await session.rooms.openBookmark(manual);
      await db.conversationsDao.setChatFlag(jid, archived: true);
      await session.conversations.restore(jid);
      expect(xmpp.joined, isEmpty);
      xmpp.failure = NicknameTakenError();
      expect(await session.rooms.join(jid), isA<NicknameTakenError>());
      expect(await nicks().first, isEmpty);
      xmpp.failure = null;
      await db.conversationsDao.upsertChat(jid, mucPrivateNonAnonymous: true);
      expect(await session.rooms.join(jid), isNull);
      expect(
        (await db.conversationsDao.getChat(jid))!.mucPrivateNonAnonymous,
        isTrue,
      );
      expect(xmpp.joined[jid], 'nick');
      expect(xmpp.conferenceBookmark(jid)!.autoJoin, isTrue);
      await session.rooms.syncBookmarks();
      expect(await nicks().first, 'nick');
      expect(await session.conversations.leaveRoom(jid), isTrue);
      expect(xmpp.conferenceBookmark(jid)!.autoJoin, isFalse);
      await session.rooms.syncBookmarks();
      expect(xmpp.left, [jid]);
      expect(await nicks().first, isEmpty);
      expect((await db.conversationsDao.watchChats().first).single.jid, jid);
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
      expect((await db.conversationsDao.watchChats().first).single.jid, jid);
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
      expect(session.rooms.rejoinFailure(jid), same(xmpp.failure));
      await session.rooms.openBookmark(auto);
      expect(await nicks().first, isEmpty);
      xmpp.failure = null;
      await session.rooms.syncBookmarks(onLogin: true);
      expect(xmpp.joined[jid], 'nick');
      expect(session.rooms.rejoinFailure(jid), isNull);
    },
  );

  test('a thrown timeout does not abort later bookmark joins', () async {
    const other = ConferenceBookmark(
      jid: 'other@conference.example.org',
      nick: 'nick',
      autoJoin: true,
    );
    xmpp.cachedBookmarks = [auto, other];
    xmpp.pendingJoin = () async {
      xmpp.pendingJoin = null;
      throw TimeoutException('join');
    };
    await session.rooms.syncBookmarks(onLogin: true);
    expect(session.rooms.rejoinFailure(jid), isA<MucServiceUnresponsive>());
    expect(await nicks().first, isEmpty);
    expect(xmpp.joined[other.jid], 'nick');
  });

  test('resume distinguishes an explicit refusal from silence', () async {
    xmpp.cachedBookmarks = [auto];
    await db.conversationsDao.upsertChat(jid, isGroup: true, mucNick: 'nick');
    xmpp.failure = MucServiceUnresponsive(jid);
    await session.rooms.resumeRooms();
    expect((await db.conversationsDao.watchRoomAccess(jid).first).nick, 'nick');
    xmpp.failure = BannedFromRoomError('Removed');
    await session.rooms.resumeRooms();
    expect(await nicks().first, isEmpty);
    expect(session.rooms.rejoinFailure(jid), same(xmpp.failure));
  });

  test(
    'bookmark changes update the title but keep the live occupant nick',
    () async {
      xmpp.cachedBookmarks = [auto];
      await session.rooms.syncBookmarks(onLogin: true);
      xmpp.cachedBookmarks = [auto.copyWith(name: 'Updated', nick: 'other')];
      await session.rooms.syncBookmarks();
      final room = (await db.conversationsDao.getChat(jid))!;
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
