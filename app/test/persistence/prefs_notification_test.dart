// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/global/global_database.dart';

void main() {
  test('notification preview defaults on and persists off', () async {
    final prefs = GlobalDatabase(NativeDatabase.memory());
    addTearDown(prefs.close);
    expect(await prefs.preferencesDao.notificationPreviewEnabled(), isTrue);
    await prefs.preferencesDao.setNotificationPreviewEnabled(false);
    expect(await prefs.preferencesDao.notificationPreviewEnabled(), isFalse);
    await prefs.preferencesDao.setNotificationPreviewEnabled(true);
    expect(await prefs.preferencesDao.notificationPreviewEnabled(), isTrue);
  });
}
