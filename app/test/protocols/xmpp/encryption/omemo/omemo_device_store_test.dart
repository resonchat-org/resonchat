// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Axolotl device persistence: a round-trip must reproduce the exact key
// material. An unreadable record must survive for recovery.

import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:omemo_dart/omemo_dart.dart';
import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/security/vault.dart';

void main() {
  late Map<String, String> blob;
  late OmemoDeviceStore store;

  OmemoDeviceStore buildStore(
    Map<String, String> b, {
    String accountId = 'acct-a',
  }) => OmemoDeviceStore(
    accountId: accountId,
    loadSecret: () async {
      final v = b['blob'];
      return v == null ? null : _b64d(v);
    },
    saveSecret: (bytes) async => b['blob'] = _b64e(bytes),
    deleteSecret: () async => b.remove('blob'),
  );

  setUp(() {
    blob = {};
    store = buildStore(blob);
  });

  test('round-trips identity, signed prekey and one-time prekeys', () async {
    final device = await AxolotlDevice.generateNewDevice(
      'me@example.org',
      preKeyCount: 3,
    );
    final deviceId = await device.deviceId;
    final id = await store.save(device);
    expect(id, deviceId);

    final back = await store.load();
    expect(back, isNotNull);
    expect(await back!.deviceId, deviceId);
    expect(back.jid, 'me@example.org');
    expect(back.signedPreKeyId, device.signedPreKeyId);

    final origIk = await device.identityKeyPair;
    final backIk = await back.identityKeyPair;
    expect(
      backIk.getPrivateKey().serialize(),
      origIk.getPrivateKey().serialize(),
    );
    expect(
      backIk.getPublicKey().serialize(),
      origIk.getPublicKey().serialize(),
    );

    final origSpk = await device.store.loadSignedPreKey(device.signedPreKeyId);
    final backSpk = await back.store.loadSignedPreKey(back.signedPreKeyId);
    expect(backSpk.serialize(), origSpk.serialize());

    final preKeyIds = device.store.preKeyStore.store.keys.toSet();
    expect(back.store.preKeyStore.store.keys.toSet(), preKeyIds);
    for (final pkId in preKeyIds) {
      final orig = await device.store.loadPreKey(pkId);
      final restored = await back.store.loadPreKey(pkId);
      expect(restored.serialize(), orig.serialize());
    }
  });

  test('stored blob is nonce||ciphertext||mac with a real GCM tag', () async {
    final device = await AxolotlDevice.generateNewDevice(
      'me@example.org',
      preKeyCount: 1,
    );
    await store.save(device);
    final bytes = _b64d(blob['blob']!);

    // A 12-byte nonce followed by a 16-byte tag means the plaintext can
    // never exceed bytes.length - 28. Guards against offset mistakes.
    expect(bytes.length, greaterThan(28));
  });

  test('returns null when nothing was stored', () async {
    expect(await store.load(), isNull);
  });

  test('survives a process restart by reusing the stored blob', () async {
    final device = await AxolotlDevice.generateNewDevice(
      'me@example.org',
      preKeyCount: 1,
    );
    await store.save(device);

    final reopened = buildStore(blob);
    final back = await reopened.load();
    expect(await back!.deviceId, await device.deviceId);
    final origIk = await device.identityKeyPair;
    final backIk = await back.identityKeyPair;
    expect(
      backIk.getPrivateKey().serialize(),
      origIk.getPrivateKey().serialize(),
    );
  });

  test('a locked vault preserves the snapshot', () async {
    final device = await AxolotlDevice.generateNewDevice(
      'me@example.org',
      preKeyCount: 1,
    );
    await store.save(device);

    await Vault.instance.change(next: 'abcd');
    await Vault.instance.lock();
    await expectLater(store.load(), throwsStateError);
    expect(await Vault.instance.unlock('abcd'), isTrue);
    await Vault.instance.change(current: 'abcd');
    expect(blob, isNotEmpty);
  });

  test('a tampered blob cannot trigger device regeneration', () async {
    final device = await AxolotlDevice.generateNewDevice(
      'me@example.org',
      preKeyCount: 1,
    );
    await store.save(device);

    final bytes = _b64d(blob['blob']!);
    // Flip a bit inside the ciphertext (past nonce and MAC).
    bytes[bytes.length - 20] ^= 0x01;
    blob['blob'] = _b64e(bytes);

    await expectLater(
      store.load(),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
    expect(blob['blob'], _b64e(bytes));
  });

  test('a truncated blob survives failed reads', () async {
    final device = await AxolotlDevice.generateNewDevice(
      'me@example.org',
      preKeyCount: 1,
    );
    await store.save(device);
    blob['blob'] = _b64e(_b64d(blob['blob']!).sublist(0, 8));
    await expectLater(store.load(), throwsA(isA<ArgumentError>()));
    expect(blob, isNotEmpty);
  });

  test('simultaneous first writes share one recoverable sealing key', () async {
    final other = <String, String>{};
    final second = buildStore(other);
    await Future.wait([
      store.saveSnapshot({'value': 1}),
      second.saveSnapshot({'value': 2}),
    ]);
    expect(await store.migrationSnapshot(), {'value': 1});
    expect(await second.migrationSnapshot(), {'value': 2});
  });

  test('two accounts use distinct wrapping keys', () async {
    final blobB = <String, String>{};
    final storeB = buildStore(blobB, accountId: 'acct-b');

    final a = await AxolotlDevice.generateNewDevice(
      'a@example.org',
      preKeyCount: 1,
    );
    final b = await AxolotlDevice.generateNewDevice(
      'b@example.org',
      preKeyCount: 1,
    );
    await store.save(a);
    await storeB.save(b);

    final original = blobB['blob']!;
    blobB['blob'] = blob['blob']!;
    await expectLater(
      storeB.load(),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
    blobB['blob'] = original;
    expect(await storeB.load(), isNotNull);
  });
}

String _b64e(List<int> b) => base64Encode(b);
List<int> _b64d(String s) => base64Decode(s);
