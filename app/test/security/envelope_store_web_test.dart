// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

@TestOn('browser')
library;

import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import 'package:resonchat/security/envelope_store_web.dart';
import 'package:resonchat/security/vault.dart';

void main() {
  late BrowserKeys keys;
  setUp(() {
    keys = BrowserKeys(name: web.window.crypto.randomUUID());
    addTearDown(() {
      web.window.localStorage.removeItem('${keys.name}.initialized');
      web.window.indexedDB.deleteDatabase(keys.name);
    });
  });

  test('only one tab can replace the expected envelope', () async {
    await keys.replace(null, 'first');
    await expectLater(keys.replace(null, 'stale'), throwsStateError);
    expect(await keys.read(), 'first');
    await keys.replace('first', 'second');
    await expectLater(keys.replace('first', 'stale'), throwsStateError);
    expect(await keys.read(), 'second');
  });

  test('browser device key retires after enabling a PIN and returns only after disabling it', () async {
    Future<SecretKey> fast(String pin, List<int> salt) async =>
        SecretKey((await Sha256().hash([...utf8.encode(pin), ...salt])).bytes);
    Future<Vault> restart() async {
      final vault = Vault(keys, device: keys, derivePassword: fast);
      await vault.initialize();
      return vault;
    }

    final first = await restart();
    final protected = await first.seal('test', [42]);
    final oldId = 'resonchat.device.${jsonDecode((await keys.read())!)[2]}';
    final second = await restart();
    expect(await second.open('test', protected), [42]);
    expect(await second.change(next: 'abcd'), isTrue);
    await expectLater(keys.load(oldId), throwsStateError);
    final third = await restart();
    expect(third.unlocked, isFalse);
    expect(await third.unlock('0000'), isFalse);
    expect(await third.unlock('ABCD'), isTrue);
    expect(await third.open('test', protected), [42]);
    expect(await third.change(current: 'ABCD'), isTrue);
    expect(await (await restart()).open('test', protected), [42]);
  });

  test(
    'deleting key storage cannot create a new master over existing files',
    () async {
      await Vault(keys, device: keys).initialize();
      web.window.indexedDB.deleteDatabase(keys.name);
      await expectLater(
        Vault(keys, device: keys).initialize(),
        throwsStateError,
      );
    },
  );

  test('lost device key does not replace the existing envelope', () async {
    await Vault(keys, device: keys).initialize();
    final record = (await keys.read())!;
    await keys.delete('resonchat.device.${jsonDecode(record)[2]}');
    await expectLater(Vault(keys, device: keys).initialize(), throwsStateError);
    expect(await keys.read(), record);
  });
}
