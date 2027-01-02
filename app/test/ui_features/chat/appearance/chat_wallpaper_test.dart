// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/appearance/chat_wallpaper.dart';
import 'package:resonchat/ui_features/chat/appearance/wallpaper_preferences.dart';

void main() {
  testWidgets(
    'legacy photos remain but patterns use the plain surface before global setup',
    (tester) async {
      final db = GlobalDatabase(NativeDatabase.memory());
      final account = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      addTearDown(account.close);
      const peer = ChatRef(
        accountId: 'one',
        conversationId: 'peer@example.org',
      );
      const room = ChatRef(
        accountId: 'two',
        conversationId: '!room:example.org',
      );
      final rows = account.conversationsDao;
      await rows.setChatAppearance(peer.conversationId, '61');
      await rows.setChatAppearance(room.conversationId, '32');
      final reads = <String>[];
      final images = <String>[];
      final container = ProviderContainer(
        overrides: [
          globalDatabaseProvider.overrideWithValue(db),
          chatProvider.overrideWith((ref, key) {
            reads.add(key);
            return rows.getChat(ChatRef.tryParse(key)!.conversationId);
          }),
          wallpaperBytesProvider.overrideWith((ref, key) {
            images.add(key);
            return null;
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const Row(
            textDirection: TextDirection.ltr,
            children: [
              Expanded(
                child: ChatWallpaper(
                  chat: peer,
                  base: Colors.white,
                  accent: Colors.blue,
                ),
              ),
              Expanded(
                child: ChatWallpaper(
                  chat: room,
                  base: Colors.white,
                  accent: Colors.blue,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      List<WallpaperSurface> surfaces() => tester
          .widgetList<WallpaperSurface>(find.byType(WallpaperSurface))
          .toList();
      Iterable<Wallpaper> patterns() =>
          surfaces().map((s) => s.appearance.wallpaper);
      expect(patterns(), [Wallpaper.custom, Wallpaper.none]);
      final plain = find.descendant(
        of: find.byType(WallpaperSurface).last,
        matching: find.byType(ColoredBox),
      );
      expect(tester.widget<ColoredBox>(plain).color, Colors.white);
      expect(images, [peer.conversationId]);
      expect(reads, [peer.key, room.key]);
      // A missing global image must never fall through to the old chat photo.
      const photo = ChatAppearance(wallpaper: Wallpaper.custom, imageSlot: 1);
      await db.preferencesDao.setString(
        prefChatWallpaperKey,
        photo.toPreference(),
      );
      container.invalidate(globalWallpaperProvider);
      await tester.pumpAndSettle();
      expect(patterns(), everyElement(Wallpaper.custom));
      expect(images, [peer.conversationId, photo.imageKey]);
      final prefs = container.read(globalWallpaperProvider.notifier);
      await expectLater(
        prefs.save(const ChatAppearance(wallpaper: Wallpaper.custom)),
        throwsStateError,
      );
      await prefs.save(const ChatAppearance(imageSlot: 1));
      container.invalidate(globalWallpaperProvider);
      await tester.pumpAndSettle();
      expect(patterns(), everyElement(Wallpaper.none));
      expect(find.byType(ImageFiltered), findsNothing);
      expect(reads, [peer.key, room.key]);
      expect(images, [peer.conversationId, photo.imageKey]);
      expect((await rows.getChat(peer.conversationId))!.appearance, '61');
      expect((await rows.getChat(room.conversationId))!.appearance, '32');
      expect(
        await db.preferencesDao.getString(prefChatWallpaperKey),
        isNotNull,
      );
    },
  );
}
