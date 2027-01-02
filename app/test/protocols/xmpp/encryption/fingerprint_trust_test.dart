// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';

void main() {
  late AccountDatabase db;
  late FingerprintTrustStore store;
  var blindTrust = true;

  setUp(() {
    db = AccountDatabase(NativeDatabase.memory());
    blindTrust = true;
    store = FingerprintTrustStore(
      db,
      blindTrustEnabled: () async => blindTrust,
    );
  });

  tearDown(() => db.close());

  for (final pq in [false, true]) {
    test(
      'ordinary trust cannot clear a device identity change (pq=$pq)',
      () async {
        const jid = 'alice@example.org';
        for (final fp in ['aa', 'bb']) {
          if (pq) {
            await store.writeOmemo2Identity(
              jid,
              fp,
              deviceId: 3,
              trust: FingerprintTrust.blind,
              active: true,
            );
          } else {
            await store.rememberDevice(
              jid: jid,
              deviceId: 3,
              fingerprint: fp,
              omemo2: false,
            );
          }
        }
        final restored = FingerprintTrustStore(
          db,
          blindTrustEnabled: () async => true,
        );
        expect((await restored.identityChanges())[(jid, 'bb')], 'aa');
        await restored.setTrust(jid, 'bb', FingerprintTrust.blind);
        expect(await restored.mayEncryptToActive(jid, 'bb'), isFalse);
        await restored.verifyLegacy(jid, 'bb');
        expect(await restored.requiresVerification(jid, 'bb'), pq);
        expect(await restored.mayEncryptToActive(jid, 'bb'), !pq);
      },
    );
  }

  test('verification on PQ ends blind trust for new classic devices', () async {
    const jid = 'alice@example.org';
    await store.writeOmemo2Identity(
      jid,
      'aa',
      deviceId: 1,
      trust: FingerprintTrust.verified,
      active: false,
    );
    await store.rememberDevice(
      jid: jid,
      deviceId: 2,
      fingerprint: 'bb',
      omemo2: false,
    );
    expect(await store.getTrust(jid, 'bb'), FingerprintTrust.undecided);
  });

  test(
    'replacement identity needs approval even with blind trust on',
    () async {
      const jid = 'alice@example.org';
      for (final fp in ['aa', 'bb']) {
        await store.rememberDevice(
          jid: jid,
          deviceId: 1,
          fingerprint: fp,
          omemo2: false,
        );
      }
      expect(await store.getTrust(jid, 'bb'), FingerprintTrust.undecided);
      expect(await store.mayEncryptToActive(jid, 'aa'), isFalse);
    },
  );

  test(
    'unseen fingerprints follow blind-trust policy (Gajim default)',
    () async {
      expect(
        await store.getTrust('alice@example.org', 'aabbcc'),
        FingerprintTrust.blind,
      );
      expect(await store.mayEncryptTo('alice@example.org', 'aabbcc'), isTrue);
    },
  );

  test(
    'only verified and untrusted identities suppress automatic blind trust',
    () async {
      const jid = 'bob@example.org';
      for (final status in FingerprintTrust.values) {
        await store.setTrust(jid, 'aa', status);
        expect(
          await store.defaultTrustFor(jid),
          status == FingerprintTrust.verified ||
                  status == FingerprintTrust.untrusted
              ? FingerprintTrust.undecided
              : FingerprintTrust.blind,
        );
      }
    },
  );

  test('blind trust off → undecided for unseen', () async {
    blindTrust = false;
    expect(
      await store.getTrust('alice@example.org', 'aabbcc'),
      FingerprintTrust.undecided,
    );
    expect(await store.mayEncryptTo('alice@example.org', 'aabbcc'), isFalse);
  });

  test('distrust is per fingerprint, not per contact', () async {
    await store.setTrust(
      'alice@example.org',
      'deadbeef',
      FingerprintTrust.untrusted,
    );
    expect(await store.mayEncryptTo('alice@example.org', 'deadbeef'), isFalse);
    // Gajim get_default_trust: once the contact has untrusted/verified
    // identities, new ones default to undecided — not blind.
    expect(
      await store.getTrust('alice@example.org', 'cafebabe'),
      FingerprintTrust.undecided,
    );
    expect(await store.mayEncryptTo('alice@example.org', 'cafebabe'), isFalse);
  });

  test('trust keys are scoped to the bare JID', () async {
    await store.setTrust(
      'alice@example.org',
      'samefp',
      FingerprintTrust.untrusted,
    );
    expect(
      await store.mayEncryptTo('bob@example.org', 'samefp'),
      isTrue,
      reason: 'same hex under another JID must not inherit distrust',
    );
  });

  test('rememberDevice seeds default trust and caches device id', () async {
    await store.rememberDevice(
      jid: 'alice@example.org',
      deviceId: 42,
      fingerprint: 'AA BB CC',
      omemo2: false,
    );
    expect(
      await store.fingerprintOfDevice('alice@example.org', 42, omemo2: false),
      'aabbcc',
    );
    expect(
      await store.getTrust('alice@example.org', 'aabbcc'),
      FingerprintTrust.blind,
    );
    final rows = await store.identitiesFor('alice@example.org');
    expect(rows, hasLength(1));
    expect(rows.single.active, isTrue);
  });

  test('verified allows encrypt; undecided does not', () async {
    await store.setTrust('alice@example.org', 'aa', FingerprintTrust.verified);
    await store.setTrust('alice@example.org', 'bb', FingerprintTrust.undecided);
    expect(await store.mayEncryptTo('alice@example.org', 'aa'), isTrue);
    expect(await store.mayEncryptTo('alice@example.org', 'bb'), isFalse);
  });

  test('a replacement key cannot inherit verification or reactivate its predecessor', () async {
    const jid = 'alice@example.org';
    final old = 'a' * 128;
    final current = '05${'b' * 64}';
    blindTrust = false;
    await store.writeOmemo2Identity(
      jid,
      old,
      deviceId: 42,
      trust: FingerprintTrust.verified,
      active: true,
    );
    await store.rememberDevice(
      jid: jid,
      deviceId: 42,
      fingerprint: current,
      omemo2: true,
    );
    await store.syncAnnouncedDevices(
      jid: jid,
      announcedIds: [42],
      omemo2: true,
    );
    expect(await store.getTrust(jid, current), FingerprintTrust.undecided);
    expect(await store.mayEncryptToActive(jid, old), isFalse);
    expect(await store.fingerprintOfDevice(jid, 42, omemo2: true), current);
  });

  test(
    'concurrent device replacements leave only one active identity',
    () async {
      const jid = 'alice@example.org';
      await Future.wait([
        for (final key in ['aa', 'bb'])
          store.rememberDevice(
            jid: jid,
            deviceId: 7,
            fingerprint: key,
            omemo2: false,
          ),
      ]);
      expect(
        (await store.identitiesFor(jid)).where((r) => r.active),
        hasLength(1),
      );
    },
  );

  test('syncAnnouncedDevices marks missing ids inactive', () async {
    await store.rememberDevice(
      jid: 'alice@example.org',
      deviceId: 1,
      fingerprint: 'aa',
      omemo2: false,
    );
    await store.rememberDevice(
      jid: 'alice@example.org',
      deviceId: 2,
      fingerprint: 'bb',
      omemo2: false,
    );
    await store.syncAnnouncedDevices(
      jid: 'alice@example.org',
      announcedIds: const [1],
      omemo2: false,
    );
    final rows = await store.identitiesFor('alice@example.org', omemo2: false);
    expect(rows.firstWhere((r) => r.deviceId == 1).active, isTrue);
    expect(rows.firstWhere((r) => r.deviceId == 2).active, isFalse);
    expect(
      await store.mayEncryptToActive('alice@example.org', 'bb'),
      isFalse,
      reason: 'inactive devices are skipped on encrypt',
    );
    expect(await store.mayEncryptToActive('alice@example.org', 'aa'), isTrue);
  });

  test('sync does not cross stacks', () async {
    await store.rememberDevice(
      jid: 'alice@example.org',
      deviceId: 7,
      fingerprint: 'classic',
      omemo2: false,
    );
    await store.rememberDevice(
      jid: 'alice@example.org',
      deviceId: 7,
      fingerprint: 'hybriddeadbeef',
      omemo2: true,
    );
    await store.syncAnnouncedDevices(
      jid: 'alice@example.org',
      announcedIds: const [],
      omemo2: false,
    );
    final rows = await store.identitiesFor('alice@example.org');
    expect(rows.map((row) => (row.omemo2, row.active)), [
      (true, true),
      (false, false),
    ]);
  });

  test('reactivating stamps lastActivation only when was inactive', () async {
    await store.rememberDevice(
      jid: 'alice@example.org',
      deviceId: 3,
      fingerprint: 'cc',
      omemo2: false,
    );
    final first = (await store.identitiesFor('alice@example.org')).single;
    await store.syncAnnouncedDevices(
      jid: 'alice@example.org',
      announcedIds: const [],
      omemo2: false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await store.syncAnnouncedDevices(
      jid: 'alice@example.org',
      announcedIds: const [3],
      omemo2: false,
    );
    final again = (await store.identitiesFor('alice@example.org')).single;
    expect(again.active, isTrue);
    expect(again.lastActivation, greaterThan(first.lastActivation));
  });

  test('unknown trust labels never authorize encryption', () {
    for (final label in [null, '', 'trusted', 'other']) {
      expect(OmemoTrust.parse(label).allowsEncrypt, isFalse, reason: label);
    }
  });
}
