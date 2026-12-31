// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omemo_pq/omemo_pq.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(OmemoPq.init);

  test('PQ snapshots do not require a platform key', () async {
    FlutterSecureStorage.setMockInitialValues({});

    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final store = Omemo2DeviceStore.database('bob', db);
    final device = await Omemo2DeviceState.generate(jid: 'bob@example.org');
    await store.save(Omemo2SealedState(device));
    FlutterSecureStorage.setMockInitialValues({});
    expect((await store.load())?.device.deviceId, device.deviceId);
  });

  test(
    'a SQLite write failure preserves existing records across reopen',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      AppOmemo2Store open() => AppOmemo2Store(
        sealed: Omemo2DeviceStore.database('bob', db),
        pins: db.devicesDao,
        trust: FingerprintTrustStore(db),
      );
      final store = open();
      final bob = await Omemo2Manager.open(store, jid: 'bob@example.org');
      const peer = 'alice@example.org';
      const fp = 'abcd';
      final session = Omemo2StoreKey.session(peer, 1);
      final pin = Omemo2StoreKey.pin(peer, fp);
      final identity = Omemo2StoreKey.identity(peer, fp);
      final old = Uint8List.fromList([1]);
      await store.commit({
        session: old,
        pin: Omemo2Pin(old),
        identity: (
          deviceId: 1,
          status: const Omemo2FingerprintStatus.activeTrusted(),
        ),
      });
      await db.customStatement('''
      CREATE TRIGGER fail_snapshot BEFORE UPDATE ON meta
      WHEN NEW.key = 'omemo2_device_blob'
      BEGIN SELECT RAISE(ABORT, 'snapshot failed'); END
    ''');
      final failure = throwsA(
        predicate<Object>((e) => e.toString().contains('snapshot failed')),
      );
      final next = Uint8List.fromList([2]);
      await expectLater(store.commit({session: next}), failure);
      await expectLater(
        store.commit({
          pin: Omemo2Pin(next, replace: true),
          identity: (
            deviceId: 1,
            status: const Omemo2FingerprintStatus.activeVerified(),
          ),
          session: null,
        }),
        failure,
      );
      for (final reader in [store, open()]) {
        expect(
          (await reader.load(Omemo2StoreKey.device))!.fingerprint,
          bob.fingerprint,
        );
        expect(await reader.load(session), old);
        expect((await reader.load(pin))!.bytes, old);
        expect(
          (await reader.load(identity))!.status.trust,
          Omemo2Trust.trusted,
        );
      }
    },
  );

  test(
    'pre-key receive persists the session and key consumption together',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      List<int>? snapshot;
      var writes = 0;
      var failWrite = false;
      final sealed = Omemo2DeviceStore(
        accountId: 'bob',
        loadSecret: () async => snapshot,
        saveSecret: (bytes) async {
          writes++;
          if (failWrite) throw StateError('device store unavailable');
          snapshot = bytes;
        },
        deleteSecret: () async => snapshot = null,
      );
      final store = AppOmemo2Store(
        sealed: sealed,
        pins: db.devicesDao,
        trust: FingerprintTrustStore(db),
      );
      final alice = await Omemo2Manager.open(
        InMemoryOmemo2Store(),
        jid: 'alice@example.org',
      );
      final bob = await Omemo2Manager.open(store, jid: 'bob@example.org');
      final bundle = (await bob.bundleToPublish(null))!;
      await alice.buildSession(bob.jid, bob.deviceId, bundle);
      final outgoing = await alice.encrypt(
        recipients: [bob.jid],
        to: bob.jid,
        body: 'hello',
      );
      final message = Omemo2EncryptedMessage.fromXml(outgoing.toXml())!;

      Future<Omemo2DecryptResult> receive() =>
          bob.decryptMessage(message, from: alice.jid, expectedTo: bob.jid);

      final pin = Omemo2StoreKey.pin(alice.jid, alice.fingerprint);
      final identity = Omemo2StoreKey.identity(alice.jid, alice.fingerprint);
      failWrite = true;
      await expectLater(receive(), throwsStateError);
      expect(await bob.hasSession(alice.jid, alice.deviceId), isFalse);
      expect(await store.load(pin), isNull);
      expect(await store.load(identity), isNull);
      final before = (await sealed.load())!;
      expect(before.sessions, isEmpty);
      expect(bob.device.preKeys.keys, before.device.preKeys.keys);
      expect(bob.device.kemPreKeys.keys, before.device.kemPreKeys.keys);

      failWrite = false;
      writes = 0;
      expect((await receive()).content?.body, 'hello');
      expect(writes, 1);
      expect((await store.load(pin))?.bytes, alice.pqIdentityKey);
      expect((await store.load(identity))?.deviceId, alice.deviceId);
      final after = (await sealed.load())!;
      expect(after.sessions.keys, [(alice.jid, alice.deviceId)]);
      expect(after.device.preKeys.length, before.device.preKeys.length - 1);
      expect(
        after.device.kemPreKeys.length,
        before.device.kemPreKeys.length - 1,
      );
    },
  );
}
