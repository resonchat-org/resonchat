// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/ui_features/chat/chat_preferences.dart';

class _DelayedPrefs extends PrefsDatabase {
  _DelayedPrefs() : super(NativeDatabase.memory());
  final initial = Completer<String?>();
  @override
  Future<String?> getString(String key) => initial.future;
}

void main() {
  test('an initial settings read cannot overwrite a user change', () async {
    final db = _DelayedPrefs();
    addTearDown(db.close);
    final toggle = ChatToggle(db, 'test');
    addTearDown(toggle.dispose);
    final values = <bool>[];
    toggle.addListener(values.add);
    await toggle.setEnabled(true);
    db.initial.complete('0');
    await Future<void>.delayed(Duration.zero);
    expect(values, [false, true]);
  });
}
