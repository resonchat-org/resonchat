// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/prefs_database.dart';

void main() {
  test('notification preview defaults on and persists off', () async {
    final prefs = PrefsDatabase(NativeDatabase.memory());
    addTearDown(prefs.close);
    expect(await prefs.notificationPreviewEnabled(), isTrue);
    await prefs.setNotificationPreviewEnabled(false);
    expect(await prefs.notificationPreviewEnabled(), isFalse);
    await prefs.setNotificationPreviewEnabled(true);
    expect(await prefs.notificationPreviewEnabled(), isTrue);
  });
}
