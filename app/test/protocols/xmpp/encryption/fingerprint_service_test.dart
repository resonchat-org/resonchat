// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_service.dart';

void main() {
  const me = 'me@example.org';
  const peer = 'other@example.org';
  late FingerprintTrustStore store;
  late FingerprintService service;
  late int current;
  late List<String> lookups;
  late List<String> invalidated;

  setUp(() {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    store = FingerprintTrustStore(db);
    current = 1;
    lookups = [];
    invalidated = [];
    service = FingerprintService(
      fingerprintTrust: store,
      myJid: () => me,
      classicDeviceId: () async => current,
      pqOmemo: null,
      omemoPubSub: () => null,
      capabilitiesFor: (jid) async {
        lookups.add(jid.toString());
        throw StateError('offline');
      },
      invalidate: (jid) => invalidated.add(jid.toString()),
    );
  });

  test('group refresh excludes self, deduplicates resources and keeps offline rows', () async {
    await store.rememberDevice(
      jid: peer,
      deviceId: 7,
      fingerprint: 'ab',
      omemo2: false,
    );
    final rows = await service.groupRows(['$me/home', '$peer/a', '$peer/b']);
    expect(lookups, [peer]);
    expect(rows.single.deviceId, 7);
    await service.setTrust(
      bareJid: peer,
      fingerprint: 'ab',
      trust: FingerprintTrust.untrusted,
    );
    final local = await service.peerRows(peer, refreshFromNetwork: false);
    expect(local.single.trust, FingerprintTrust.untrusted);
    await service.remove(bareJid: '$peer/a', fingerprint: 'ab');
    expect(invalidated, [peer]);
    expect(await service.peerRows(peer, refreshFromNetwork: false), isEmpty);
    expect(lookups, [peer]);
  });

  test('own device exclusion follows the live id after regeneration', () async {
    for (final id in [1, 2]) {
      await store.rememberDevice(
        jid: me,
        deviceId: id,
        fingerprint: 'a$id',
        omemo2: false,
      );
    }
    expect(
      (await service.otherDevices(refreshFromNetwork: false)).single.deviceId,
      2,
    );
    current = 2;
    expect(
      (await service.otherDevices(refreshFromNetwork: false)).single.deviceId,
      1,
    );
    expect(lookups, isEmpty);
  });
}
