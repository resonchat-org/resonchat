// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/security/vault.dart';

void main() {
  test(
    'manual lock drains outstanding work before allowing another session',
    () async {
      final lock = AppLock.instance;
      final pending = Completer<void>();
      lock.onClose = () => pending.future;
      addTearDown(() => lock.onClose = null);
      await lock.change(next: 'abcd');
      lock.lockNow();
      final unlocking = lock.tryUnlock('abcd');
      await Future<void>.delayed(Duration.zero);
      expect(lock.locked, isTrue);
      expect(Vault.instance.unlocked, isFalse);
      pending.complete();
      expect(await unlocking, isTrue);
      await lock.change(current: 'abcd');
    },
  );

  test('a background round trip cancels an in-flight unlock', () async {
    final lock = AppLock.instance;
    final pending = Completer<void>();
    lock.onClose = () => pending.future;
    addTearDown(() => lock.onClose = null);
    await lock.change(next: 'abcd');
    lock.lockNow();
    final result = lock.tryUnlock('abcd');
    await Future<void>.delayed(Duration.zero);
    lock.background();
    lock.resume();
    pending.complete();
    expect(await result, isFalse);
    expect(lock.locked, isTrue);
    expect(await lock.tryUnlock('abcd'), isTrue);
    await lock.change(current: 'abcd');
  });

  test('a failed close is retried before unlock', () async {
    final lock = AppLock.instance;
    var attempts = 0;
    lock.onClose = () async {
      if (++attempts == 1) throw StateError('interrupted');
    };
    addTearDown(() => lock.onClose = null);
    await lock.change(next: 'abcd');
    lock.lockNow();
    expect(await lock.tryUnlock('0000'), isFalse);
    expect(attempts, 2);
    expect(await lock.tryUnlock('abcd'), isTrue);
    await lock.change(current: 'abcd');
  });

  test(
    'background during PIN change locks with the committed password',
    () async {
      final lock = AppLock.instance;
      await lock.change(next: 'abcd');
      final rotation = lock.change(current: 'abcd', next: '1234');
      lock.background();
      lock.resume();
      expect(lock.locked, isTrue);
      expect(lock.pendingLock, isTrue);
      await rotation;
      expect(lock.pendingLock, isFalse);
      expect(lock.locked, isTrue);
      expect(await lock.tryUnlock('abcd'), isFalse);
      expect(await lock.tryUnlock('1234'), isTrue);
      await lock.change(current: '1234');
    },
  );

  testWidgets(
    'background grace period can be cancelled and does not restart on duplicate lifecycle events',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      final lock = AppLock.instance;
      await tester.runAsync(() async {
        await prefs.preferencesDao.setString('lock_delay', '30');
        await lock.load(prefs);
        await lock.change(next: 'abcd');
        await prefs.close();
      });
      lock.background();
      await tester.pump(const Duration(seconds: 25));
      lock.resume();
      await tester.pump(const Duration(seconds: 15));
      expect(lock.locked, isFalse);
      lock.background();
      await tester.pump(const Duration(seconds: 25));
      lock.background();
      await tester.pump(const Duration(seconds: 5));
      expect(lock.locked, isTrue);
      lock.resume();
      expect(await lock.tryUnlock('ABCD'), isTrue);
      await lock.change(current: 'abcd');
    },
  );

  test('PIN symbols map top-left → bottom-right', () {
    expect(pinSymbolAt(0, 0), '0');
    expect(pinSymbolAt(0, 3), '3');
    expect(pinSymbolAt(1, 0), '4');
    expect(pinSymbolAt(3, 3), 'F');
  });

  test('isValidAppLockPin accepts 4–16 hex digits', () {
    expect(isValidAppLockPin('0123'), isTrue);
    expect(isValidAppLockPin('abcd'), isTrue);
    expect(isValidAppLockPin('0123456789ABCDEF'), isTrue);
    expect(isValidAppLockPin('01'), isFalse);
    expect(isValidAppLockPin('0123456789ABCDEF0'), isFalse);
    expect(isValidAppLockPin('12G4'), isFalse);
  });
}
