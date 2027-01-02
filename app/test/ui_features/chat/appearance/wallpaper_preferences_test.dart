// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/persistence/chat_background.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/appearance/wallpaper_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;
  late GlobalDatabase db;
  late ProviderContainer container;
  late WallpaperPreferences prefs;
  const first = ChatAppearance(wallpaper: Wallpaper.custom, imageSlot: 0);
  const second = ChatAppearance(wallpaper: Wallpaper.custom, imageSlot: 1);
  final original = img.encodeJpg(img.Image(width: 2100, height: 16));
  final other = img.encodePng(img.Image(width: 30, height: 20));
  setUp(() async {
    root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    db = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    container = ProviderContainer(
      overrides: [globalDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    expect(await container.read(globalWallpaperProvider.future), isNull);
    prefs = container.read(globalWallpaperProvider.notifier);
    await prefs.save(
      first,
      replacement: await WallpaperImage.read(Stream.value(original)),
    );
  });

  test(
    'switching to plain preserves the encrypted original and photo edits',
    () async {
      final file = root.listSync(recursive: true).whereType<File>().single;
      final sealed = await file.readAsBytes();
      expect(sealed, isNot(equals(original)));
      const edit = ChatAppearance(
        imageSlot: 0,
        crop: Rect.fromLTRB(.25, 0, .8, 1),
        blur: 18,
        filter: WallpaperFilter.warm,
      );
      await prefs.save(edit);
      expect(await file.readAsBytes(), sealed);
      expect(await readChatBackground(edit.imageKey!), original);
      container.invalidate(globalWallpaperProvider);
      expect(
        (await container.read(globalWallpaperProvider.future))!.toPreference(),
        edit.toPreference(),
      );
    },
  );

  test(
    'failed preference commit removes only the new slot and permits a retry',
    () async {
      final replacement = await WallpaperImage.read(Stream.value(other));
      await db.customStatement(
        "CREATE TRIGGER fail_save BEFORE UPDATE ON prefs BEGIN SELECT RAISE(ABORT, 'write failed'); END",
      );
      await expectLater(
        prefs.save(second, replacement: replacement),
        throwsA(anything),
      );
      expect(container.read(globalWallpaperProvider).requireValue, same(first));
      expect(
        await db.preferencesDao.getString(prefChatWallpaperKey),
        first.toPreference(),
      );
      expect(await readChatBackground(first.imageKey!), original);
      expect(await readChatBackground(second.imageKey!), isNull);
      await db.customStatement('DROP TRIGGER fail_save');
      await prefs.save(second, replacement: replacement);
      expect(await readChatBackground(first.imageKey!), isNull);
      expect(await readChatBackground(second.imageKey!), other);
      expect(
        await db.preferencesDao.getString(prefChatWallpaperKey),
        second.toPreference(),
      );
      await prefs.save(const ChatAppearance());
      expect(await readChatBackground(second.imageKey!), isNull);
      expect(
        await db.preferencesDao.getString(prefChatWallpaperKey),
        const ChatAppearance().toPreference(),
      );
    },
  );

  test('failed image writes and overlapping or stale saves cannot replace the active image', () async {
    final replacement = await WallpaperImage.read(Stream.value(other));
    await expectLater(
      prefs.save(first, replacement: replacement),
      throwsStateError,
    );
    await expectLater(prefs.save(second), throwsStateError);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      paths,
      (_) => throw PlatformException(code: 'unavailable'),
    );
    final failed = expectLater(
      prefs.save(second, replacement: replacement),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(prefs.save(const ChatAppearance()), throwsStateError);
    await failed;
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    expect(
      await db.preferencesDao.getString(prefChatWallpaperKey),
      first.toPreference(),
    );
    expect(await readChatBackground(first.imageKey!), original);
    expect(await readChatBackground(second.imageKey!), isNull);
  });
}
