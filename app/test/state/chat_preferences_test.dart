// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/chat_preferences.dart';

class _DelayedPrefs extends PreferencesDao {
  _DelayedPrefs() : super(GlobalDatabase(NativeDatabase.memory()));
  final initial = Completer<String?>();
  @override
  Future<String?> getString(String key) => initial.future;
}

class _FailingPrefs extends PreferencesDao {
  _FailingPrefs() : super(GlobalDatabase(NativeDatabase.memory()));

  @override
  Future<void> setString(String key, String value) async {
    if (value == '0') throw StateError('write failed');
    await super.setString(key, value);
  }
}

void main() {
  test(
    'a strict default can be overridden without changing the mode',
    () async {
      final db = GlobalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = db.preferencesDao;
      await prefs.setStrictSecurity(true);
      final toggle = ChatToggle(prefs, 'example', strictDefaultValue: true);
      addTearDown(toggle.dispose);
      final loaded = Completer<void>();
      toggle.addListener((value) {
        if (value && !loaded.isCompleted) loaded.complete();
      });
      await loaded.future;
      await toggle.setEnabled(false);
      expect(
        await prefs.readBool(
          'example',
          defaultValue: true,
          strictDefaultValue: true,
        ),
        isFalse,
      );
      expect(await prefs.strictSecurity(), isTrue);
    },
  );

  test(
    'automatic previews wait for preferences and respect a saved opt-out',
    () async {
      for (final stored in [null, '0']) {
        final db = _DelayedPrefs();
        addTearDown(db.attachedDatabase.close);
        final toggle = ChatToggle(db, 'links', defaultEnabled: true);
        addTearDown(toggle.dispose);
        final values = <bool>[];
        toggle.addListener(values.add);
        expect(values, [false]);
        db.initial.complete(stored);
        await Future<void>.delayed(Duration.zero);
        expect(values.last, stored == null);
      }
    },
  );
  test('a failed toggle leaves the last saved setting active', () async {
    final db = _FailingPrefs();
    addTearDown(db.attachedDatabase.close);
    final toggle = ChatToggle(db, 'test');
    addTearDown(toggle.dispose);
    final values = <bool>[];
    toggle.addListener(values.add);
    final first = toggle.setEnabled(true);
    await expectLater(toggle.setEnabled(false), throwsStateError);
    await first;
    expect(values, [false, true]);
    expect(await db.getString('test'), '1');
  });

  test('an initial settings read cannot overwrite a user change', () async {
    final db = _DelayedPrefs();
    addTearDown(db.attachedDatabase.close);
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
