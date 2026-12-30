// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/notifications/quiet_hours.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/persistence/quiet_hours.dart';

void main() {
  test('app and OS sharing defaults apply to both protocols', () async {
    final prefs = PrefsDatabase(NativeDatabase.memory());
    addTearDown(prefs.close);
    const option = StatusSharing.appInfo;
    expect(option.appliesTo(ProtocolId.matrix), isTrue);
    expect(option.appliesTo(ProtocolId.xmpp), isTrue);
    expect(await option.read(prefs), isTrue);
    expect(await StatusSharing.osInfo.read(prefs), isFalse);
    await option.write(prefs, false);
    expect(await option.read(prefs), isFalse);
    expect(await StatusSharing.timeZone.read(prefs), isFalse);
  });

  test(
    'sharing time is opt-in and independent of other status controls',
    () async {
      final db = PrefsDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      expect(await StatusSharing.timeZone.read(db), isFalse);
      await StatusSharing.timeZone.write(db, true);
      await StatusSharing.presence.write(db, false);
      expect(await StatusSharing.timeZone.read(db), isTrue);
      expect(await StatusSharing.readReceipts.read(db), isTrue);
      expect(await StatusSharing.presence.read(db), isFalse);
    },
  );

  test(
    'stranger messages require review and calls and alerts default off',
    () async {
      final prefs = PrefsDatabase(NativeDatabase.memory());
      addTearDown(prefs.close);
      expect(await prefs.strangerMessages(), StrangerMessages.review);
      expect(await prefs.strangerCalls(), isFalse);
      expect(await prefs.strangerAlerts(), isFalse);
    },
  );

  test('no preferences or corrupt values never opt in', () async {
    final db = PrefsDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await db.callPolicy(), (false, false));
    await db.setString('calls', 'true');
    expect(await db.callPolicy(), (false, false));
    await db.setCallPolicy(true, true);
    expect(await db.callPolicy(), (true, true));
  });

  test('invalid quiet hours fall back independently without losing the enabled flag', () async {
    final db = PrefsDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const custom = QuietHours(enabled: true, startMinutes: 0, endMinutes: 1439);
    await saveQuietHours(custom, prefs: db);
    expect(await loadQuietHours(db), custom);
    await db.setString('pref_quiet_hours_end', '1440');
    expect(
      await loadQuietHours(db),
      custom.copyWith(endMinutes: kDefaultQuietEndMinutes),
    );
    await db.setString('pref_quiet_hours_start', 'invalid');
    expect(await loadQuietHours(db), const QuietHours(enabled: true));
  });
}
