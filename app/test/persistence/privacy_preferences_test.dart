// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/notifications/quiet_hours.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/quiet_hours.dart';
import 'package:resonchat/untracker/prefs.dart';

void main() {
  test(
    'security defaults respect explicit preferences across mode changes',
    () async {
      final db = GlobalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = db.preferencesDao;
      expect(await loadRemoveTrackingEnabled(db), isFalse);
      expect((await prefs.mapPreview()).enabled, '1');
      await prefs.setStrictSecurity(true);
      expect(await loadRemoveTrackingEnabled(db), isTrue);
      expect((await prefs.mapPreview()).enabled, '0');
      expect(await prefs.callPolicy(), (false, false));
      expect(await StatusSharing.osInfo.read(db), isFalse);
      expect(await StatusSharing.timeZone.read(db), isFalse);
      expect(await StatusSharing.appInfo.read(db), isTrue);
      expect(await StatusSharing.presence.read(db), isTrue);
      expect(await StatusSharing.readReceipts.read(db), isTrue);
      await StatusSharing.appInfo.write(db, false);
      await prefs.setCallPolicy(true, false);
      expect(await prefs.callPolicy(), (true, false));
      await prefs.setStrictSecurity(false);
      expect(await StatusSharing.appInfo.read(db), isFalse);
      expect(await StatusSharing.timeZone.read(db), isTrue);
      expect(await loadRemoveTrackingEnabled(db), isFalse);
    },
  );
  test('app and OS sharing defaults apply to both protocols', () async {
    final prefs = GlobalDatabase(NativeDatabase.memory());
    addTearDown(prefs.close);
    const option = StatusSharing.appInfo;
    expect(option.appliesTo(ProtocolId.matrix), isTrue);
    expect(option.appliesTo(ProtocolId.xmpp), isTrue);
    expect(await option.read(prefs), isTrue);
    expect(await StatusSharing.osInfo.read(prefs), isTrue);
    await option.write(prefs, false);
    expect(await option.read(prefs), isFalse);
    expect(await StatusSharing.timeZone.read(prefs), isTrue);
  });

  test(
    'sharing time is on by default and independent of other status controls',
    () async {
      final db = GlobalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      expect(await StatusSharing.timeZone.read(db), isTrue);
      await StatusSharing.timeZone.write(db, false);
      await StatusSharing.presence.write(db, false);
      expect(await StatusSharing.timeZone.read(db), isFalse);
      expect(await StatusSharing.readReceipts.read(db), isTrue);
      expect(await StatusSharing.presence.read(db), isFalse);
    },
  );

  test(
    'stranger messages require review and calls and alerts default off',
    () async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      addTearDown(prefs.close);
      expect(
        await prefs.preferencesDao.strangerMessages(),
        StrangerMessages.review,
      );
      expect(await prefs.preferencesDao.strangerCalls(), isFalse);
      expect(await prefs.preferencesDao.strangerAlerts(), isFalse);
    },
  );

  test('calls default on while corrupt values stay off', () async {
    final db = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await db.preferencesDao.callPolicy(), (true, false));
    await db.preferencesDao.setString('calls', 'true');
    expect(await db.preferencesDao.callPolicy(), (false, false));
    await db.preferencesDao.setCallPolicy(true, true);
    expect(await db.preferencesDao.callPolicy(), (true, true));
  });

  test('invalid quiet hours fall back independently without losing the enabled flag', () async {
    final db = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const custom = QuietHours(enabled: true, startMinutes: 0, endMinutes: 1439);
    await saveQuietHours(custom, prefs: db);
    expect(await loadQuietHours(db), custom);
    await db.preferencesDao.setString('pref_quiet_hours_end', '1440');
    expect(
      await loadQuietHours(db),
      custom.copyWith(endMinutes: kDefaultQuietEndMinutes),
    );
    await db.preferencesDao.setString('pref_quiet_hours_start', 'invalid');
    expect(await loadQuietHours(db), const QuietHours(enabled: true));
  });
}
