// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';

void main() {
  group('legacy conversation storage', () {
    // The legacy column remains intact for older clients and imports.
    late AccountDatabase db;
    setUp(() => db = AccountDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    Future<String?> appearanceOf(String jid) async {
      final rows = await db.conversationsDao.watchChats().first;
      for (final c in rows) {
        if (c.jid == jid) return c.appearance;
      }
      return null;
    }

    test('a conversation starts with no override', () async {
      await db.conversationsDao.upsertChat('a@example.org');
      expect(await appearanceOf('a@example.org'), '');
    });

    test('legacy patterns stay stored but display as plain', () async {
      await db.conversationsDao.upsertChat('a@example.org');
      await db.conversationsDao.setChatAppearance('a@example.org', '41');
      final raw = await appearanceOf('a@example.org');
      expect(raw, '41');
      expect(ChatAppearance.decode(raw).wallpaper, Wallpaper.none);
    });

    test('is per conversation', () async {
      await db.conversationsDao.upsertChat('a@example.org');
      await db.conversationsDao.upsertChat('b@example.org');
      await db.conversationsDao.setChatAppearance('a@example.org', '20');
      expect(await appearanceOf('b@example.org'), '');
    });

    test('can be set before the conversation has a row', () async {
      await db.conversationsDao.setChatAppearance('new@example.org', '61');
      expect(
        ChatAppearance.decode(await appearanceOf('new@example.org')).wallpaper,
        Wallpaper.custom,
      );
    });

    test('clearing restores the default rather than storing a default', () {
      return db.conversationsDao.setChatAppearance('a@example.org', '20').then((
        _,
      ) async {
        await db.conversationsDao.setChatAppearance('a@example.org', null);
        expect(await appearanceOf('a@example.org'), '');
        expect(ChatAppearance.decode('').wallpaper, Wallpaper.none);
      });
    });
  });
}
