// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/security/app_lock.dart';

void main() {
  testWidgets(
    'background grace period can be cancelled and does not restart on duplicate lifecycle events',
    (tester) async {
      final prefs = PrefsDatabase(NativeDatabase.memory());
      final lock = AppLock.instance;
      await tester.runAsync(() async {
        await prefs.setString('lock_delay', '30');
        await prefs.setString('pref_app_lock_enabled', '1');
        await prefs.setString('pref_app_lock_password_hash', 'test');
        await lock.load(prefs);
        await prefs.close();
      });
      expect(lock.needsDisguise, isTrue);
      lock.unlock();
      lock.background();
      await tester.pump(const Duration(seconds: 25));
      lock.resume();
      await tester.pump(const Duration(seconds: 15));
      expect(lock.needsDisguise, isFalse);
      lock.background();
      await tester.pump(const Duration(seconds: 25));
      lock.background();
      await tester.pump(const Duration(seconds: 5));
      expect(lock.needsDisguise, isTrue);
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

  test('hashAppLockPin is case-insensitive', () async {
    final a = await hashAppLockPin('abcd');
    final b = await hashAppLockPin('ABCD');
    expect(a, b);
    expect(a.length, 64);
  });
}
