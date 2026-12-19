// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;
import 'package:moxxmpp/moxxmpp.dart' show ConferenceBookmark;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/store.dart';
import 'package:resonchat/protocols/protocol.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/conversations.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

class _TestProtocol implements Protocol {
  @override
  ProtocolId get id => ProtocolId.xmpp;
  @override
  Future<AccountSession> openSession(
    StoredAccount account,
    AppDatabase db,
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
    AppDatabase db,
    ConversationVisibility visibility,
  ) async {
    final store = DriftMatrixStore(db);
    final network = mx.FakeMatrixApi();
    final client = mx.Client(
      account.id,
      httpClient: network,
      database: mx.MatrixSdkDatabase(account.id, store),
    );
    client.rooms.add(
      mx.Room(id: const mx.RoomId('!room:example.org'), client: client),
    );
    return MatrixSession(account, client, network, store, visibility);
  }
}

class _Session implements AccountSession {
  _Session(this.account, this.db);
  final AppDatabase db;
  @override
  StoredAccount account;
  bool closed = false;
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

  @override
  ConnectionStatus get status => ConnectionStatus.disconnected;
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  Stream<SessionUpdate> get updates => const Stream.empty();
  @override
  Future<bool> connect() async => account.userId != 'fail@example.org';
  @override
  void requestConnect() {}

  @override
  Future<void> dispose() async {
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
  late AccountStore store;
  late Map<String, AppDatabase> dbs;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    store = AccountStore();
    dbs = {};
    hub = AccountHub(
      protocols: [_TestProtocol(), _MatrixProtocol()],
      store: store,
      openDatabase: (id) async {
        final db = AppDatabase(NativeDatabase.memory());
        dbs[id] = db;
        return db;
      },
    );
    await store.saveAll([alice, bob]);
  });
  tearDown(() => hub.dispose());

  test('protocol is required and conversation keys are opaque', () {
    final loaded = StoredAccount.fromJson(alice.toJson());
    expect(loaded.identity, (ProtocolId.xmpp, 'alice@example.org'));
    expect(loaded.id, 'a');
    expect((loaded.config as XmppConfig).jid, 'alice@example.org/Phone');
    const key = 'a\x1fChat/Case:Server';
    expect(ChatRef.tryParse(key)!.key, key);
    expect(ChatRef.tryParse(key)!.conversationId, 'Chat/Case:Server');
    expect(ChatRef.tryParse('missing-account'), isNull);
    expect(
      () => StoredAccount.fromJson({...alice.toJson(), 'protocol': 'other'}),
      throwsArgumentError,
    );
  });

  test('one conversation address in two accounts stays separate in inbox and archive', () async {
    await hub.openSessions();
    const peer = 'same@example.org';
    await dbs['a']!.upsertChat(peer, at: DateTime(2025));
    await dbs['b']!.upsertChat(peer, at: DateTime(2024));
    await dbs['b']!.setChatFlag(peer, pinned: true);
    final rows = await hub.watchMergedChats().firstWhere(
      (list) => list.length == 2 && list.first.chat.pinned,
    );
    expect(rows.map((r) => r.ref.key), ['b\x1f$peer', 'a\x1f$peer']);
    await dbs['a']!.setChatFlag(peer, archived: true);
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
      final db = AppDatabase(NativeDatabase.memory());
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
      const group = ConferenceBookmark(
        jid: 'group@conference.example.org',
        nick: 'Ali',
        autoJoin: true,
      );
      await session.roster.saveConferenceBookmarks([group]);
      final bookmarks = session.contacts.watchBookmarks();
      final row = (await bookmarks.first).single;
      expect(row.autoJoin, isTrue);
      expect(row.remove, isNotNull);
      await row.open();
      expect((await db.getChat(group.jid))!.mucNick, 'Ali');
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
      final first = hub.session('m')! as MatrixSession;
      expect(
        (await container.read(bookmarksProvider.future)).single.account.id,
        'm',
      );
      await hub.setEnabled('m', false);
      expect(first.closed, isTrue);
      expect(await container.read(bookmarksProvider.future), isEmpty);
      await hub.setEnabled('m', true);
      expect(hub.session('m'), isNot(same(first)));
      expect(
        (await container.read(bookmarksProvider.future)).single.roomId,
        '!room:example.org',
      );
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
      await dbs['a']!.upsertChat('friend@example.org');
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

  test(
    'Matrix search matches the displayed edit at the original anchor',
    () async {
      await store.saveAll([
        StoredAccount(
          id: 'm',
          config: const MatrixConfig('@alice:example.org'),
        ),
      ]);
      await hub.openSessions();
      final session = hub.session('m')! as MatrixSession;
      final client = session.client;
      final room = client.rooms.single;
      Future<void> save(
        String id,
        String body,
        int minute, {
        bool foreign = false,
      }) async {
        final event = mx.Event(
          content: {
            'msgtype': 'm.text',
            'body': body,
            if (minute > 0) ...{
              'm.relates_to': {
                'rel_type': 'm.replace',
                'event_id': r'$original',
              },
              'm.new_content': {'msgtype': 'm.text', 'body': body},
            },
          },
          type: mx.EventTypes.Message,
          eventId: mx.EventId(id),
          senderId: mx.UserId(foreign ? '@mallory:test' : '@alice:test'),
          originServerTs: DateTime.utc(2026, 1, 1, 0, minute),
          room: room,
        );
        await client.database.storeEventUpdate(
          room.id,
          event,
          mx.EventUpdateType.timeline,
          client,
        );
      }

      await save(r'$original', 'old', 0);
      await save(r'$first', 'earlier', 1);
      await save(r'$second', 'Current', 2);
      await save(r'$foreign', 'forged', 3, foreign: true);
      final matches = await session.conversations.search('current').first;
      expect(matches.single.anchor, r'$original');
      expect(matches.single.body, 'Current');
      expect(await session.conversations.search('old').first, isEmpty);
      expect(await session.conversations.search('forged').first, isEmpty);
    },
  );

  test('restoring an XMPP conversation is scoped to its account', () async {
    await hub.openSessions();
    const peer = 'friend@example.org';
    for (final id in ['a', 'b']) {
      await dbs[id]!.upsertChat(peer);
      await dbs[id]!.setChatFlag(peer, archived: true);
    }
    await hub.session('a')!.conversations.restore(peer);
    expect((await dbs['a']!.getChat(peer))!.archived, isFalse);
    expect((await dbs['b']!.getChat(peer))!.archived, isTrue);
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
