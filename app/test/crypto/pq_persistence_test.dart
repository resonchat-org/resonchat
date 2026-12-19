// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omemo_pq/omemo_pq.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pin_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/store.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(OmemoPq.init);

  test(
    'an unreadable keystore entry leaves the PQ snapshot recoverable',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      const secure = FlutterSecureStorage();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = Omemo2DeviceStore.database('bob', db);
      final device = await Omemo2DeviceState.generate(jid: 'bob@example.org');
      await store.save(Omemo2SealedState(device));
      final key = await secure.read(key: store.sealingKeyName);
      await secure.write(key: store.sealingKeyName, value: 'invalid!');
      await expectLater(store.load(), throwsFormatException);
      await secure.write(key: store.sealingKeyName, value: key);
      expect((await store.load())?.device.deviceId, device.deviceId);
    },
  );

  test(
    'pre-key receive persists the session and key consumption together',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = AppDatabase(NativeDatabase.memory());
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
        pins: Omemo2PqPinDatabase(db),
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

      failWrite = true;
      await expectLater(receive(), throwsStateError);
      expect(await bob.hasSession(alice.jid, alice.deviceId), isFalse);
      final before = (await sealed.load())!;
      expect(before.sessions, isEmpty);
      expect(bob.device.preKeys.keys, before.device.preKeys.keys);
      expect(bob.device.kemPreKeys.keys, before.device.kemPreKeys.keys);

      failWrite = false;
      writes = 0;
      expect((await receive()).content?.body, 'hello');
      expect(writes, 1);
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
