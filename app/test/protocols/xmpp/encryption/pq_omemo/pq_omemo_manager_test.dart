// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;
import 'package:omemo_pq/omemo_pq.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/store.dart';

class _Pep extends Fake implements OmemoPubSub {
  @override
  final failures = KeyFailures();
  final bundles = <(String, int), Omemo2Bundle>{};
  var active = 0;
  var peak = 0;
  var fetched = 0;

  @override
  Future<({Set<int> devices, bool listReadable})> fetchPqDeviceIds(
    JID jid,
  ) async => (
    devices: {
      for (final (owner, id) in bundles.keys)
        if (owner == jid.toString()) id,
    },
    listReadable: true,
  );

  @override
  Future<Omemo2Bundle?> getPqBundle(JID jid, int deviceId) async {
    fetched++;
    active++;
    if (active > peak) peak = active;
    await Future<void>.value();
    active--;
    return bundles[(jid.toString(), deviceId)];
  }
}

class _Sender extends PqOmemoManager {
  _Sender(_Pep pep, AppOmemo2Store store)
    : super(omemoPubSub: () => pep, store: store);

  @override
  Future<bool> publish({bool force = false}) async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(OmemoPq.init);

  test(
    'PQ initialisation waits for the stream publisher before opening storage',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      var reads = 0;
      final sender = PqOmemoManager(
        omemoPubSub: () => null,
        store: AppOmemo2Store(
          sealed: Omemo2DeviceStore(
            accountId: 'sender',
            loadSecret: () async {
              reads++;
              return null;
            },
            saveSecret: (_) async {},
            deleteSecret: () async {},
          ),
          pins: db.devicesDao,
          trust: FingerprintTrustStore(db),
        ),
      );
      expect(await sender.initialise('me@example.org'), isFalse);
      expect(reads, 0);
    },
  );

  test(
    'a transient storage error does not regenerate an existing device',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      List<int>? snapshot;
      var failRead = false;
      final sealed = Omemo2DeviceStore(
        accountId: 'sender',
        loadSecret: () async {
          if (failRead) {
            failRead = false;
            throw StateError('storage temporarily unavailable');
          }
          return snapshot;
        },
        saveSecret: (bytes) async => snapshot = bytes,
        deleteSecret: () async => snapshot = null,
      );
      const me = 'me@example.org';
      final device = await Omemo2DeviceState.generate(jid: me);
      await sealed.save(Omemo2SealedState(device));
      final previous = snapshot;
      failRead = true;
      final sender = _Sender(
        _Pep(),
        AppOmemo2Store(
          sealed: sealed,
          pins: db.devicesDao,
          trust: FingerprintTrustStore(db),
        ),
      );
      expect(await sender.initialise(me), isFalse);
      expect(snapshot, previous);
      expect(await sender.initialise(me), isTrue);
      expect(sender.manager!.fingerprint, device.fingerprint);
      expect(await sender.initialise(me, forceNew: true), isTrue);
      expect(sender.manager!.fingerprint, device.fingerprint);
      expect(await sender.initialise('other@example.org'), isTrue);
      expect(sender.manager!.jid, 'other@example.org');
      expect(sender.manager!.fingerprint, isNot(device.fingerprint));
    },
  );

  test('regeneration replaces the device and sessions in one write', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final sealed = Omemo2DeviceStore.database('sender', db);
    final store = AppOmemo2Store(
      sealed: sealed,
      pins: db.devicesDao,
      trust: FingerprintTrustStore(db),
    );
    const me = 'me@example.org';
    final sender = _Sender(_Pep(), store);
    expect(await sender.initialise(me, classicDeviceId: 42), isTrue);
    final before = sender.manager!;
    final peer = await Omemo2Manager.open(
      InMemoryOmemo2Store(),
      jid: 'peer@example.org',
    );
    await before.buildSession(
      peer.jid,
      peer.deviceId,
      (await peer.bundleToPublish(null))!,
    );
    await db.customStatement('''
      CREATE TRIGGER fail_regeneration BEFORE INSERT ON meta
      WHEN NEW.key = 'omemo2_device_blob'
      BEGIN SELECT RAISE(ABORT, 'regeneration failed'); END
    ''');
    Future<bool> regenerate() =>
        sender.regenerate(bareJid: me, classicDeviceId: 42);
    expect(await regenerate(), isFalse);
    expect(sender.manager, same(before));
    final previous = (await sealed.load())!;
    expect(previous.device.fingerprint, before.fingerprint);
    expect(previous.sessions, hasLength(1));
    await db.customStatement('DROP TRIGGER fail_regeneration');
    expect(await regenerate(), isTrue);
    final next = (await sealed.load())!;
    expect(next.device.fingerprint, isNot(before.fingerprint));
    expect(next.device.deviceId, 42);
    expect(next.sessions, isEmpty);
    expect(
      await store.pinnedPqIdentity(peer.jid, peer.fingerprint),
      peer.pqIdentityKey,
    );
  });

  test('room bundles share a limit and each outgoing message commits all sessions once', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    List<int>? snapshot;
    var writes = 0;
    var failWrite = false;
    final store = AppOmemo2Store(
      sealed: Omemo2DeviceStore(
        accountId: 'sender',
        loadSecret: () async => snapshot,
        saveSecret: (bytes) async {
          writes++;
          if (failWrite) throw StateError('write failed');
          snapshot = bytes;
        },
        deleteSecret: () async => snapshot = null,
      ),
      pins: db.devicesDao,
      trust: FingerprintTrustStore(db),
    );
    const me = 'me@example.org';
    const room = 'room@conference.example.org';
    final pep = _Pep();
    final sender = _Sender(pep, store);
    sender.attachCapabilities(
      CapabilityService(omemoPubSub: () => pep, ourDeviceId: () async => null),
    );
    expect(await sender.initialise(me), isTrue);
    pep.bundles[(me, sender.deviceId!)] = (await sender.manager!
        .bundleToPublish(null))!;
    final self = await sender.encrypt(
      recipients: [me],
      to: me,
      body: 'self',
      acceptEmpty: true,
    );
    expect(
      self.message,
      isNotNull,
      reason: 'a single-device self-chat is valid',
    );
    final members = <Omemo2Manager>[];
    for (var i = 0; i < kBundleFetchConcurrency + 1; i++) {
      final member = await Omemo2Manager.open(
        InMemoryOmemo2Store(),
        jid: 'user$i@example.org',
      );
      pep.bundles[(member.jid, member.deviceId)] = (await member
          .bundleToPublish(null))!;
      members.add(member);
    }
    Future<PqSendResult> send(String body) => sender.encrypt(
      recipients: [for (final m in members) m.jid, members.first.jid],
      to: room,
      body: body,
    );
    final first = await send('first');
    expect(first.message, isNotNull);
    expect(pep.peak, kBundleFetchConcurrency);
    final before = (await store.sealed.load())!.sessions;
    expect(before, hasLength(members.length));
    failWrite = true;
    await expectLater(send('failed'), throwsStateError);
    await expectLater(
      store.deleteSession(members.first.jid, members.first.deviceId),
      throwsStateError,
    );
    expect((await store.sealed.load())!.sessions, before);
    for (final (jid, rid) in before.keys) {
      expect(await store.loadSession(jid, rid), before[(jid, rid)]);
    }
    failWrite = false;
    writes = 0;
    final second = await send('second');
    expect(writes, 1);
    expect(pep.fetched, members.length);
    for (final member in members) {
      for (final (message, body) in [
        (first.message!, 'first'),
        (second.message!, 'second'),
      ]) {
        final result = await member.decryptMessage(
          Omemo2EncryptedMessage.fromXml(message.toXml())!,
          from: me,
          expectedTo: room,
        );
        expect(result.content?.body, body);
      }
    }
    final last = members.last;
    await store.setFingerprintStatus(
      last.jid,
      last.fingerprint,
      const Omemo2FingerprintStatus(Omemo2Trust.undecided, active: true),
    );
    final blocked = await send('unapproved');
    expect(blocked.blockedReason, PqBlockReason.undecidedDevice);
    expect(blocked.blockedJid, last.jid);
    expect(writes, 1);
    await store.setFingerprintStatus(
      last.jid,
      last.fingerprint,
      const Omemo2FingerprintStatus(Omemo2Trust.untrusted, active: true),
    );
    final partial = await send('incomplete');
    expect(partial.blockedReason, PqBlockReason.noTrustedDevice);
    expect(partial.blockedJid, last.jid);
    expect(writes, 1);

    final peer = members.first;
    expect(
      await sender.prepareDevices(peer.jid, {peer.deviceId, peer.deviceId + 1}),
      isFalse,
    );
    final fetched = pep.fetched;
    final reviewed = await sender.encrypt(
      recipients: [peer.jid],
      reviewed: {
        peer.jid: {peer.deviceId},
      },
      to: peer.jid,
      body: 'reviewed',
    );
    expect(pep.fetched, fetched);
    final received = await peer.decryptMessage(
      reviewed.message!,
      from: me,
      expectedTo: peer.jid,
    );
    expect(received.content?.body, 'reviewed');
  });
}
