// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/security/envelope_store_io.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/security/vault.dart';

class _Interrupt implements EnvelopeStore {
  _Interrupt(this.store, this.after);
  final EnvelopeStore store;
  final bool after;
  @override
  Future<String?> read() => store.read();
  @override
  Future<void> replace(String? expected, String value) async {
    if (after) await store.replace(expected, value);
    throw StateError('simulated process death');
  }
}

void main() {
  late Directory root;
  late NativeEnvelopeStore store;
  const device = FlutterSecureStorage();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('vault');
    store = NativeEnvelopeStore(directory: () async => root);
    addTearDown(() => root.deleteSync(recursive: true));
  });

  Future<SecretKey> fast(String pin, List<int> salt) async =>
      SecretKey((await Sha256().hash([...salt, ...utf8.encode(pin)])).bytes);
  Future<Vault> restart() async {
    final vault = Vault(store, derivePassword: fast);
    await vault.initialize();
    return vault;
  }

  test(
    'changing unlock method rewraps one key and preserves exact passwords',
    () async {
      const password = '  Café in the rain 🍵 ';
      final vault = await restart();
      final key = await vault.derive('media');
      expect(await vault.change(next: '1234'), isTrue);
      final before = await store.read();
      expect(
        await vault.change(
          current: '0000',
          method: LockMethod.password,
          next: password,
        ),
        isFalse,
      );
      expect(
        await vault.change(
          current: '1234',
          method: LockMethod.password,
          next: '1234',
        ),
        isFalse,
      );
      expect(
        await vault.change(current: '1234', method: LockMethod.password),
        isFalse,
      );
      expect(await store.read(), before);
      expect(
        await vault.change(
          current: '1234',
          method: LockMethod.password,
          next: password,
        ),
        isTrue,
      );
      final reboot = await restart();
      expect(reboot.method, LockMethod.password);
      expect(await reboot.unlock('1234'), isFalse);
      expect(await reboot.unlock(password.trim()), isFalse);
      expect(await reboot.unlock(password.toLowerCase()), isFalse);
      expect(
        await reboot.unlock(password.replaceFirst('é', 'e\u0301')),
        isTrue,
      );
      expect(await reboot.derive('media'), key);
      expect(
        await reboot.change(
          current: password,
          method: LockMethod.pin,
          next: '12af',
        ),
        isTrue,
      );
      final restored = await restart();
      expect(restored.method, LockMethod.pin);
      expect(await restored.unlock('12AF'), isTrue);
      expect(await restored.derive('media'), key);
    },
  );

  test(
    'a forged unlock method fails authentication even with the same input',
    () async {
      final vault = await restart();
      const value = 'ABCD1234567890EF';
      await vault.change(next: value, method: LockMethod.password);
      final before = (await store.read())!;
      final record = jsonDecode(before) as List;
      record[1] = true;
      await store.replace(before, jsonEncode(record));
      final reboot = await restart();
      expect(await reboot.unlock(value), isFalse);
    },
  );

  test('version 1 PIN derivation matches libargon2', () async {
    final salt = List.generate(16, (index) => index);
    final key = await Vault(store).derivePassword('ABCDEF12', salt);
    expect(
      base64Encode(await key.extractBytes()),
      'NohYMzdEYGfBrkMX7pxZOd3UVmTVPlNlWH+JjNJJFQE=',
    );
  });

  test(
    'production Argon2id survives process loss with no device fallback',
    () async {
      final vault = Vault(store);
      await vault.initialize();
      final before = await vault.derive('database/a');
      expect(await vault.change(next: 'abcd2345'), isTrue);
      expect(await device.readAll(), isEmpty);
      final reboot = Vault(store);
      await reboot.initialize();
      expect(reboot.unlocked, isFalse);
      await expectLater(reboot.derive('database/a'), throwsStateError);
      expect(await reboot.unlock('ABCD2345'), isTrue);
      expect(await reboot.derive('database/a'), before);
      expect(await reboot.derive('database/b'), isNot(before));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'wrong credentials never replace the envelope, rotations keep all data',
    () async {
      final vault = await restart();
      final key = await vault.derive('media');
      await vault.change(next: '1234');
      final old = await store.read();
      expect(await vault.change(current: '4321'), isFalse);
      expect(await vault.change(next: 'aaaa'), isFalse);
      expect(await store.read(), old);
      expect(await vault.change(current: '1234', next: 'aaaa'), isTrue);
      final reboot = await restart();
      expect(await reboot.unlock('1234'), isFalse);
      expect(await reboot.unlock('aaaa'), isTrue);
      expect(await reboot.change(current: 'aaaa'), isTrue);
      expect(await (await restart()).derive('media'), key);
      await reboot.lock();
      await expectLater(reboot.derive('media'), throwsStateError);
    },
  );

  test('lost device key and corrupt or missing metadata fail closed', () async {
    await restart();
    final raw = await store.read();
    await device.deleteAll();
    await expectLater(restart(), throwsStateError);
    expect(await store.read(), raw);
    await store.replace(raw, 'broken');
    await expectLater(restart(), throwsFormatException);
    expect(await store.read(), 'broken');
    File('${root.path}/resonchat.keys').deleteSync();
    File('${root.path}/resonchat.sqlite3').writeAsStringSync('existing');
    await expectLater(restart(), throwsStateError);
  });

  for (final after in [false, true]) {
    test(
      'crash ${after ? "after" : "before"} PIN commit preserves the database key',
      () async {
        final before = await (await restart()).derive('database/account');
        final dying = Vault(_Interrupt(store, after), derivePassword: fast);
        await dying.initialize();
        await expectLater(dying.change(next: '1234'), throwsStateError);
        expect(dying.protected, after);
        final recovered = await restart();
        expect(recovered.protected, after);
        if (after) {
          expect(await device.readAll(), isEmpty);
          expect(await recovered.unlock('1234'), isTrue);
        }
        expect(await recovered.derive('database/account'), before);
      },
    );
  }

  test('stale writers cannot replace a committed PIN', () async {
    final first = await restart();
    final second = await restart();
    await first.change(next: 'abcd');
    await expectLater(second.change(next: '1234'), throwsStateError);
    expect(await (await restart()).unlock('abcd'), isTrue);
  });
}
