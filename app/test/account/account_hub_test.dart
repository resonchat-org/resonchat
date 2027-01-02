// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;
import 'package:moxxmpp/moxxmpp.dart' show ConferenceBookmark, XMLNode;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/platform/android_keepalive.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/protocol.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/conversations.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

import '../protocols/matrix/session_fixture.dart';

class _TestProtocol implements Protocol {
  @override
  ProtocolId get id => ProtocolId.xmpp;
  @override
  Future<AccountSession> openSession(
    StoredAccount account,
    AccountDatabase db,
    ConversationVisibility visibility,
  ) async {
    if (account.id == 'bad') throw StateError('Cannot open');
    return _Session(account, db);
  }

  @override
  void setForeground(bool foreground) {}
  @override
  Future<void> start() async {}
  @override
  void dispose() {}
}

class _MatrixProtocol extends _TestProtocol {
  @override
  ProtocolId get id => ProtocolId.matrix;
  @override
  Future<AccountSession> openSession(
    StoredAccount account,
    AccountDatabase db,
    ConversationVisibility visibility,
  ) async => createMatrixSession(account, db, visibility);
}

class _Delivery extends Fake implements DeliveryAdapter {
  @override
  bool get ready => false;
}

class _Session implements AccountSession {
  @override
  late final outbox = Outbox(_Delivery(), db);

  @override
  Future<void> setSharing(StatusSharing setting, bool enabled) async {}
  @override
  CallService get calls => throw UnimplementedError();
  _Session(this.account, this.db);
  final AccountDatabase db;
  @override
  StoredAccount account;
  bool closed = false;
  Future<void> Function()? onDispose;
  @override
  ContactService get contacts => throw UnimplementedError();
  @override
  late final ConversationService conversations = XmppConversations(
    account,
    db,
    XmppService(),
  );
  @override
  MessagingService messaging(String id, {SendOptions? options}) =>
      throw UnimplementedError();
  @override
  Timeline timeline(String id) => throw UnimplementedError();
  @override
  void updateAccount(StoredAccount account) {
    this.account = account;
  }

  ConnectionStatus _status = ConnectionStatus.disconnected;
  final _changes = StreamController<void>.broadcast();
  @override
  ConnectionStatus get status => _status;

  void setStatus(ConnectionStatus next) {
    _status = next;
    _changes.add(null);
  }

  void emitChanged() => _changes.add(null);

  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<SessionUpdate> get updates => const Stream.empty();
  @override
  Future<bool> connect() async => account.userId != 'fail@example.org';
  @override
  void requestConnect() {}

  @override
  Future<void> dispose() async {
    await onDispose?.call();
    await _changes.close();
    closed = true;
  }

  @override
  Future<bool> publishDisplayName(String name) async => true;
  @override
  Future<bool> unregister() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const alice = StoredAccount(
    id: 'a',
    config: XmppConfig('alice@example.org/Phone', 'pw', null),
  );
  const bob = StoredAccount(
    id: 'b',
    config: XmppConfig('bob@example.org', 'pw', null),
  );
  late AccountHub hub;
  late AccountsDao store;
  late Map<String, AccountDatabase> dbs;

  setUp(() async {
    installGlobalDatabase(GlobalDatabase(NativeDatabase.memory()));
    addTearDown(closeGlobalDatabase);
    store = globalDatabase.accountsDao;
    dbs = {};
    hub = AccountHub(
      protocols: [_TestProtocol(), _MatrixProtocol()],
      store: store,
      openDatabase: (id) async {
        final db = AccountDatabase(NativeDatabase.memory());
        dbs[id] = db;
        return db;
      },
    );
    await store.saveAll([alice, bob]);
  });
  tearDown(() => hub.dispose());

  test(
    'a failed shutdown drains peers and cannot trap the next unlock',
    () async {
      await hub.start();
      installAccountHub(hub);
      final aliceSession = hub.session('a') as _Session;
      final bobSession = hub.session('b') as _Session;
      aliceSession.onDispose = () async => throw StateError('cleanup failed');
      await expectLater(closeAccountHub(), throwsStateError);
      expect(bobSession.closed, isTrue);
      await closeAccountHub();
    },
  );

  test('cleanup runs in order even after multiple failures', () async {
    final steps = <int>[];
    final first = StateError('first');
    await expectLater(
      closeSessionResources([
        () => throw first,
        () async {
          steps.add(1);
          throw StateError('second');
        },
        () => steps.add(2),
      ]),
      throwsA(same(first)),
    );
    expect(steps, [1, 2]);
  });

  test(
    'Android keeps the service until the last enabled account leaves',
    () async {
      const channel = MethodChannel('org.resonchat.resonchat/keepalive');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final actions = <(String, int?, int?)>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final arguments = call.arguments is Map
            ? call.arguments as Map
            : const <Object?, Object?>{};
        actions.add((
          call.method,
          (arguments['enabledAccounts'] as num?)?.toInt(),
          (arguments['connectedAccounts'] as num?)?.toInt(),
        ));
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      addTearDown(AndroidKeepAlive.stop);
      await hub.start();
      expect(actions, [('start', 2, 0)]);
      await hub.setEnabled('a', false);
      expect(actions.where((call) => call.$1 == 'stop'), isEmpty);
      expect(actions.last.$1, 'start');
      await hub.removeAccount('b');
      expect(actions.last.$1, 'stop');
      await hub.setEnabled('a', true);
      expect(actions.last, ('start', 1, 0));
      await hub.setEnabled('a', false);
      expect(actions.last.$1, 'stop');
    },
  );

  test('Android connection counts follow every enabled protocol', () async {
    final matrix = StoredAccount(
      id: 'm',
      config: const MatrixConfig('@alice:example.org'),
    );
    await store.saveAll([alice, matrix]);
    const channel = MethodChannel('org.resonchat.resonchat/keepalive');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <(String, int?, int?)>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final arguments = call.arguments is Map
          ? call.arguments as Map
          : const <Object?, Object?>{};
      calls.add((
        call.method,
        (arguments['enabledAccounts'] as num?)?.toInt(),
        (arguments['connectedAccounts'] as num?)?.toInt(),
      ));
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    addTearDown(AndroidKeepAlive.stop);

    await hub.openSessions();
    expect(calls, isEmpty);
    await hub.setEnabled('a', false);
    expect(calls.last, ('start', 1, 0));
    (hub.session('m')! as MatrixSession).status = ConnectionStatus.connected;
    await hub.setEnabled('a', true);
    expect(calls.last, ('start', 2, 1));
    await hub.setEnabled('m', false);
    await hub.setEnabled('a', false);
    expect(calls.last.$1, 'stop');
  });

  test(
    'Android status updates are deduplicated and stop with the service',
    () async {
      const channel = MethodChannel('org.resonchat.resonchat/keepalive');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <(String, int?, int?)>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final arguments = call.arguments is Map
            ? call.arguments as Map
            : const <Object?, Object?>{};
        calls.add((
          call.method,
          (arguments['enabledAccounts'] as num?)?.toInt(),
          (arguments['connectedAccounts'] as num?)?.toInt(),
        ));
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      addTearDown(AndroidKeepAlive.stop);

      await hub.start();
      final aliceSession = hub.session('a')! as _Session;
      final bobSession = hub.session('b')! as _Session;
      aliceSession.setStatus(ConnectionStatus.connected);
      await pumpEventQueue();
      expect(calls.last, ('updateStatus', 2, 1));
      final beforeDuplicate = calls.length;
      aliceSession.emitChanged();
      await pumpEventQueue();
      expect(calls, hasLength(beforeDuplicate));
      bobSession.setStatus(ConnectionStatus.connected);
      await pumpEventQueue();
      expect(calls.last, ('updateStatus', 2, 2));
      await hub.setEnabled('a', false);
      await pumpEventQueue();
      expect(calls.last, ('start', 1, 1));
      await hub.setEnabled('b', false);
      await pumpEventQueue();
      expect(calls.last.$1, 'stop');
      expect(calls.where((call) => call.$1 == 'start'), hasLength(2));
    },
  );

  for (final remove in [true, false]) {
    test(
      '${remove ? 'removal' : 'disable'} detaches the session before shutdown finishes',
      () async {
        await hub.openSessions();
        installAccountHub(hub);
        final container = ProviderContainer.test();
        final owner = container.listen(accountSessionProvider('a'), (_, _) {});
        final session = owner.read()! as _Session;
        final other = hub.session('b');
        final closing = Completer<void>();
        final release = Completer<void>();
        session.onDispose = () {
          closing.complete();
          return release.future;
        };
        final revision = hub.sessionRevision;
        final change = remove
            ? hub.removeAccount('a')
            : hub.setEnabled('a', false);
        await closing.future;
        try {
          expect(session.closed, isFalse);
          expect(hub.session('a'), isNull);
          expect(owner.read(), isNull);
          expect(hub.session('b'), same(other));
          expect(hub.accounts.map((a) => a.id), remove ? ['b'] : ['a', 'b']);
          expect(hub.sessionRevision, revision + 1);
        } finally {
          release.complete();
          await change;
        }
        expect(session.closed, isTrue);
        expect(hub.sessionRevision, revision + 1);
      },
    );
  }

  test(
    'one budget across accounts evicts older thumbnails before room data',
    () async {
      await hub.openSessions();
      final a = dbs['a']!, b = dbs['b']!;
      await a.cacheDao.storeThumbnail('first', 'r', Uint8List(300000));
      await a.cacheDao.storeThumbnail('second', 'r', Uint8List(300000));
      await a.roomsDao.saveRoomMembers('room', 'members');
      await b.roomsDao.saveRoomDescription('room', 'd' * 500000);
      await b.metadataDao.setMetaValue('draft:room', 'keep');
      await hub.setCacheLimitMb(1);
      expect(await a.cacheDao.cachedAvatar('first'), isNull);
      expect(await a.cacheDao.cachedAvatar('second'), isNotNull);
      expect((await a.roomsDao.roomMemberBlobs())['room'], 'members');
      expect((await b.roomsDao.roomDescription('room'))?.length, 500000);
      await b.roomsDao.saveRoomMembers('room', 'x' * 600000);
      await hub.setCacheLimitMb(1);
      expect(await a.cacheDao.cachedAvatar('second'), isNull);
      expect(await b.roomsDao.roomDescription('room'), isNull);
      expect((await b.roomsDao.roomMemberBlobs())['room']?.length, 600000);
      expect(await b.metadataDao.metaValue('draft:room'), 'keep');
    },
  );

  test('disabled Matrix caches count without starting a session or evicting history', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/disabled.db');
    final disabled = StoredAccount(
      id: 'm',
      config: const MatrixConfig('@me:example.org'),
      enabled: false,
    );
    await store.saveAll([alice, disabled]);
    final db = AccountDatabase(NativeDatabase(file));
    final sdk = DriftMatrixStore(db);
    await sdk.openBox<Map>('box_room_members').put('user', {
      'displayname': 'x' * 600000,
    });
    await sdk.openBox<String>('box_events').put('event', 'history');
    await sdk.openBox<String>('box_client').put('olm_account', 'device');
    await db.close();
    hub.dispose();
    hub = AccountHub(
      protocols: [_TestProtocol()],
      store: store,
      openDatabase: (id) async => AccountDatabase(
        id == 'm' ? NativeDatabase(file) : NativeDatabase.memory(),
      ),
    );
    await hub.openSessions();
    await hub.database('a').customStatement(
      "INSERT INTO roster_entries(jid,name) VALUES ('peer',?)",
      ['x' * 500000],
    );
    final usage = await hub.storageUsage();
    final matrix = usage.entries.singleWhere((e) => e.key.id == 'm');
    expect(matrix.value.cacheBytes, greaterThan(600000));
    await hub.setCacheLimitMb(1);
    final after = await hub.storageUsage();
    expect(after[matrix.key]!.cacheBytes, 0);
    final xmpp = after.entries.singleWhere((e) => e.key.id == 'a');
    expect(xmpp.value.cacheBytes, greaterThan(500000));
    expect(await hub.clearSelectedStorage({xmpp.key: xmpp.value}), isTrue);
    expect((await hub.storageUsage())[xmpp.key]!.cacheBytes, 0);
    expect(hub.session('m'), isNull);
    final reopened = AccountDatabase(NativeDatabase(file));
    addTearDown(reopened.close);
    final check = DriftMatrixStore(reopened);
    expect(await check.openBox<Map>('box_room_members').get('user'), isNull);
    expect(await reopened.metadataDao.metaValue('matrix_members_evicted'), '1');
    expect(await check.openBox<String>('box_events').get('event'), 'history');
    expect(
      await check.openBox<String>('box_client').get('olm_account'),
      'device',
    );
  });

  test('concurrent connection and name changes preserve both fields', () async {
    await hub.openSessions();
    const replacement = XmppConfig(
      'alice@example.org/Phone',
      'new',
      'chat.example.org',
    );
    await Future.wait([
      hub.updateAccount(alice.id, config: replacement),
      hub.setDisplayName(alice.id, '  Alice  '),
    ]);
    for (final account in [
      hub.accounts.firstWhere((a) => a.id == alice.id),
      (await store.loadAll()).firstWhere((a) => a.id == alice.id),
      (hub.session(alice.id) as _Session).account,
    ]) {
      expect(account.displayName, 'Alice');
      expect((account.config as XmppConfig).host, replacement.host);
    }
    await expectLater(
      hub.updateAccount(alice.id, config: bob.config),
      throwsArgumentError,
    );
  });

  test('migration only disables the exported identity after saving', () async {
    await hub.openSessions();
    final other = hub.session('b');
    for (final saved in [false, true]) {
      final old = hub.session('a') as _Session;
      await hub.migrateOffline(alice, (db) async {
        expect(old.closed, isTrue);
        expect(hub.session('a'), isNull);
        return saved;
      }, leaveDisabled: (result) => result);
      expect(hub.session('a') == null, saved);
      expect(
        (await store.loadAll()).firstWhere((a) => a.id == 'a').enabled,
        !saved,
      );
      expect(hub.session('b'), same(other));
    }
  });

  test('exporting a disabled account never starts a session', () async {
    final disabled = bob.copyWith(enabled: false);
    await store.saveAll([alice, disabled]);
    await hub.openSessions();
    final other = hub.session(alice.id);
    await hub.migrateOffline(disabled, (db) async {
      expect(hub.session(bob.id), isNull);
      await db.customSelect('SELECT 1').getSingle();
    });
    expect(hub.session(bob.id), isNull);
    expect(hub.session(alice.id), same(other));
    expect(hub.accounts.singleWhere((a) => a.id == bob.id).enabled, isFalse);
  });

  test('one conversation address in two accounts stays separate in inbox and archive', () async {
    await hub.openSessions();
    const peer = 'same@example.org';
    await dbs['a']!.conversationsDao.upsertChat(peer, at: DateTime(2025));
    await dbs['b']!.conversationsDao.upsertChat(peer, at: DateTime(2024));
    await dbs['b']!.conversationsDao.setChatFlag(peer, pinned: true);
    final rows = await hub.watchMergedChats().firstWhere(
      (list) => list.length == 2 && list.first.chat.pinned,
    );
    expect(rows.map((r) => r.ref.key), ['b\x1f$peer', 'a\x1f$peer']);
    await dbs['a']!.conversationsDao.setChatFlag(peer, archived: true);
    final archived = await hub
        .watchMergedChats(archivedOnly: true)
        .firstWhere((list) => list.isNotEmpty);
    expect(archived.single.account.id, 'a');
    final before = hub.session('b') as _Session;
    await hub.setEnabled('b', false);
    expect(before.closed, isTrue);
    expect(hub.session('b'), isNull);
    expect(await hub.snapshotChats(), isEmpty);
    await hub.setEnabled('b', true);
    expect(hub.session('b'), isNot(same(before)));
  });

  test(
    'XMPP group list observes the saved bookmarks through final removal',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final protocol = XmppProtocol(wakeScheduler: NoopWakeScheduler());
      addTearDown(protocol.dispose);
      final session = XmppSession(
        owner: protocol,
        visibility: ConversationVisibility(),
        account: alice,
        db: db,
        xmpp: XmppService(),
      );
      addTearDown(session.dispose);
      final group = ConferenceBookmark(
        jid: 'group@conference.example.org',
        nick: 'Ali',
        autoJoin: true,
        extensions: [
          XMLNode.xmlns(tag: 'label', xmlns: 'urn:test', text: 'A & B'),
        ],
      );
      await session.roster.saveConferenceBookmarks([group]);
      final saved = (await session.roster.loadConferenceBookmarks()).single;
      expect(saved.extensions.single.xmlns, 'urn:test');
      expect(saved.extensions.single.innerText(), 'A & B');
      final bookmarks = session.contacts.watchBookmarks();
      final row = (await bookmarks.first).single;
      expect(row.autoJoin, isTrue);
      expect(row.remove, isNotNull);
      await row.open();
      expect((await db.conversationsDao.getChat(group.jid))!.mucNick, 'Ali');
      final cleared = bookmarks.firstWhere((rows) => rows.isEmpty);
      await session.roster.saveConferenceBookmarks([]);
      await cleared;
    },
  );

  test(
    'group subscriptions follow a disabled and reopened Matrix session',
    () async {
      await store.saveAll([
        const StoredAccount(
          id: 'm',
          config: MatrixConfig('@alice:example.org'),
        ),
      ]);
      await hub.openSessions();
      installAccountHub(hub);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // Keep the subscription active across account changes, as the UI does.
      final bookmarks = container.listen(bookmarksProvider.future, (_, _) {});
      final first = hub.session('m')! as MatrixSession;
      expect((await bookmarks.read()).single.account.id, 'm');
      await hub.setEnabled('m', false);
      expect(first.closed, isTrue);
      expect(await bookmarks.read(), isEmpty);
      await hub.setEnabled('m', true);
      expect(hub.session('m'), isNot(same(first)));
      expect((await bookmarks.read()).single.roomId, '!room:example.org');
    },
  );

  test('failure to open an account leaves it disabled', () async {
    await store.saveAll([alice.copyWith(id: 'bad', enabled: false)]);
    await hub.openSessions();
    await expectLater(hub.setEnabled('bad', true), throwsStateError);
    expect(hub.accounts.single.enabled, isFalse);
    expect((await store.loadAll()).single.enabled, isFalse);
    expect(hub.sessions, isEmpty);
  });

  test(
    'Matrix and XMPP share the inbox but archive and disable independently',
    () async {
      final matrix = StoredAccount(
        id: 'm',
        config: const MatrixConfig('@alice:example.org'),
      );
      await store.saveAll([alice, matrix]);
      await hub.openSessions();
      await dbs['a']!.conversationsDao.upsertChat('friend@example.org');
      final rows = await hub.watchMergedChats().firstWhere(
        (rows) => rows.length == 2,
      );
      expect(
        rows.map((r) => r.account.protocol),
        unorderedEquals(ProtocolId.values),
      );
      final room = rows.singleWhere((r) => r.account.id == 'm');
      expect(room.ref.conversationId, '!room:example.org');
      await hub.session('m')!.conversations.archive(room.chat.id);
      final archived = await hub
          .watchMergedChats(archivedOnly: true)
          .firstWhere((rows) => rows.isNotEmpty);
      expect(archived.single.ref, room.ref);
      final session = hub.session('m')! as MatrixSession;
      final client = session.client;
      const dm = mx.RoomId('!dm:example.org');
      client.accountData['m.direct'] = mx.BasicEvent(
        type: 'm.direct',
        content: {
          '@bob:example.org': [dm],
        },
      );
      client.rooms.addAll([
        mx.Room(id: dm, client: client),
        mx.Room(
          id: const mx.RoomId('!invite:example.org'),
          client: client,
          membership: mx.Membership.invite,
        ),
      ]);
      final group = (await session.contacts.watchBookmarks().first).single;
      expect(group.ref, room.ref);
      expect(group.remove, isNull);
      await group.open();
      expect(await session.conversations.watch(archived: true).first, isEmpty);
      await hub.setEnabled('m', false);
      expect((await hub.snapshotChats()).single.account.id, 'a');
      expect(await hub.snapshotChats(archivedOnly: true), isEmpty);
    },
  );

  test('restoring an XMPP conversation is scoped to its account', () async {
    await hub.openSessions();
    const peer = 'friend@example.org';
    for (final id in ['a', 'b']) {
      await dbs[id]!.conversationsDao.upsertChat(peer);
      await dbs[id]!.conversationsDao.setChatFlag(peer, archived: true);
    }
    await hub.session('a')!.conversations.restore(peer);
    expect((await dbs['a']!.conversationsDao.getChat(peer))!.archived, isFalse);
    expect((await dbs['b']!.conversationsDao.getChat(peer))!.archived, isTrue);
  });

  test('concurrent logins reuse the same local session', () async {
    await hub.openSessions();
    final first = hub.session('a');
    await Future.wait([
      for (final pw in ['pw2', 'pw3'])
        hub.addAndConnect(XmppConfig('ALICE@example.org/desktop', pw, null)),
    ]);
    expect(hub.session('a'), same(first));
    expect(hub.sessions, hasLength(2));
    expect((hub.accounts.first.config as XmppConfig).password, 'pw3');
  });

  test('failed login and server refusal preserve stored accounts', () async {
    await hub.openSessions();
    expect(
      await hub.addAndConnect(
        const XmppConfig('fail@example.org', 'bad', null),
      ),
      isFalse,
    );
    expect(await hub.removeAccount('a', unregisterOnServer: true), isFalse);
    expect(hub.sessions, hasLength(2));
    expect(await store.loadAll(), hasLength(2));
  });

  test(
    'one failed session does not prevent the next account opening',
    () async {
      await store.saveAll([alice.copyWith(id: 'bad'), bob]);
      await hub.openSessions();
      expect(hub.sessions.single.account.id, 'b');
      expect(hub.accounts, hasLength(2));
    },
  );
}
