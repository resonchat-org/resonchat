// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_core/windows/window_frame.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/appearance/chat_wallpaper.dart';
import 'package:resonchat/ui_features/chat/appearance/wallpaper_preferences.dart';
import 'package:resonchat/ui_features/chat/media/crop_rotation_wheel.dart';
import 'package:resonchat/ui_features/chat/media/crop_selection.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/settings/mobile_wallpaper_preview.dart';
import 'package:resonchat/ui_features/settings/wallpaper_settings.dart';

Widget _desktopHost(BuildContext context, Widget? child) =>
    ShellOverlay(child: DesktopWindows(child: child!));

final class _Photo extends PlatformFile with Fake {
  _Photo(this.bytes);
  final Uint8List bytes;

  @override
  int lengthSync() => bytes.length;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

class _Picker extends FilePickerPlatform {
  PlatformFile? result;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(type, FileType.image);
    return result;
  }
}

void main() {
  for (final (width, lang, scale) in [(442.0, 'zh', 1.0), (296.0, 'en', 1.3)]) {
    testWidgets('wallpaper tools keep their inset at $width dp', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: lang == 'zh' ? AppThemeTokens.light() : AppThemeTokens.dark(),
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width),
                child: const WallpaperTools(
                  blur: SizedBox(height: 72, width: double.infinity),
                  filter: SizedBox(height: 140, width: double.infinity),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final panel = find.byType(WallpaperTools);
      final buttons = find.descendant(
        of: panel,
        matching: find.byWidgetPredicate((w) => w is TextButton),
      );
      expect(buttons, findsNWidgets(2));
      for (final button in [buttons.first, buttons.last, buttons.last]) {
        await tester.tap(button);
        await tester.pumpAndSettle();
        final inset = tester.getRect(panel).deflate(8);
        for (final control in [buttons.first, buttons.last]) {
          final rect = tester.getRect(control);
          expect(rect.intersect(inset), rect);
        }
        expect(
          tester
              .getRect(buttons.first)
              .inflate(2)
              .overlaps(tester.getRect(buttons.last).inflate(2)),
          isFalse,
        );
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets(
    'desktop photo preview scrolls at 130% and discards edits on Escape',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 500);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final db = GlobalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final originalPicker = FilePickerPlatform.instance;
      final picker = _Picker();
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = originalPicker);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [globalDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            builder: _desktopHost,
            theme: AppThemeTokens.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: WallpaperSetting()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final entry = find.byType(WallpaperSetting);
      final l = tester.element(entry).l10n;
      await tester.tap(entry);
      await tester.pumpAndSettle();
      final preview = find.byType(WallpaperSurface);
      WallpaperSurface surface() => tester.widget<WallpaperSurface>(preview);
      final choose = find.text(l.wallpaperPhoto);
      final apply = find.text(l.wallpaperApply);
      final cancel = find.text(l.cancel);
      final canvas = tester.getRect(preview);
      expect(canvas.height, greaterThan(200));
      expect(tester.getTopLeft(choose).dy, greaterThan(canvas.bottom));
      expect(apply.hitTestable(), findsOneWidget);
      expect(cancel.hitTestable(), findsOneWidget);
      final footer = tester.getRect(apply);

      await tester.ensureVisible(choose);
      await tester.pumpAndSettle();
      expect(choose.hitTestable(), findsOneWidget);
      final bytes = img.encodePng(img.Image(width: 90, height: 60));
      picker.result = _Photo(bytes);
      // Await the real image codec outside the test's fake clock.
      final button = tester.widget<FilledButton>(
        find.ancestor(
          of: choose,
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        ),
      );
      await tester.runAsync(button.onPressed! as Future<void> Function());
      await tester.pumpAndSettle();
      expect(surface().bytes, bytes);
      expect(surface().appearance.wallpaper, Wallpaper.custom);
      expect(tester.getRect(preview), canvas);
      expect(await db.preferencesDao.getString(prefChatWallpaperKey), isNull);

      final warm = find.text(l.wallpaperWarm);
      await tester.ensureVisible(warm);
      await tester.tap(warm);
      await tester.pumpAndSettle();
      expect(surface().appearance.filter, WallpaperFilter.warm);
      expect(tester.getRect(preview).top, lessThan(canvas.top));
      expect(tester.getRect(apply), footer);
      expect(apply.hitTestable(), findsOneWidget);
      expect(cancel.hitTestable(), findsOneWidget);

      final replace = find.text(l.wallpaperReplace);
      picker.result = null;
      await tester.ensureVisible(replace);
      await tester.tap(replace);
      await tester.pumpAndSettle();
      expect(surface().bytes, bytes);
      expect(surface().appearance.filter, WallpaperFilter.warm);
      expect(find.text(l.wallpaperInvalidPhoto), findsNothing);
      tester.view.physicalSize = const Size(820, 560);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(replace).dx,
        greaterThan(tester.getRect(preview).right),
      );
      final frame = tester.getRect(find.byType(WindowFrame));
      await tester.dragFrom(
        frame.centerRight - const Offset(3, 0),
        const Offset(-300, 0),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(replace).dy,
        greaterThan(tester.getRect(preview).bottom),
      );
      expect(surface().bytes, bytes);
      expect(surface().appearance.filter, WallpaperFilter.warm);
      expect(apply.hitTestable(), findsOneWidget);
      expect(cancel.hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(preview, findsNothing);
      expect(await db.preferencesDao.getString(prefChatWallpaperKey), isNull);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  for (final (platform, size) in [
    (TargetPlatform.android, const Size(320, 580)),
    (TargetPlatform.linux, const Size(1080, 720)),
  ]) {
    testWidgets(
      'wallpaper edits stay on the original and reopen at the saved selection',
      (tester) async {
        final mobile = platform == TargetPlatform.android;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final db = GlobalDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        const initial = ChatAppearance(
          wallpaper: Wallpaper.custom,
          imageSlot: 0,
          blur: 2,
          filter: WallpaperFilter.warm,
        );
        await db.preferencesDao.setString(
          prefChatWallpaperKey,
          initial.toPreference(),
        );
        final bytes = img.encodePng(img.Image(width: 200, height: 100));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              globalDatabaseProvider.overrideWithValue(db),
              wallpaperBytesProvider(initial.imageKey!)
                  .overrideWith((_) => bytes),
            ],
            child: MaterialApp(
              builder: mobile ? null : _desktopHost,
              theme: platform == TargetPlatform.android
                  ? AppThemeTokens.dark()
                  : AppThemeTokens.light(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: WallpaperSetting()),
            ),
          ),
        );
        final entry = find.byType(WallpaperSetting);
        final context = tester.element(entry);
        final l = context.l10n;
        await tester.runAsync(
          () => precacheImage(wallpaperPhoto(bytes), context),
        );
        await tester.pumpAndSettle();
        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        await tap(entry);
        final preview = find.byType(WallpaperSurface);
        ChatAppearance draft() =>
            tester.widget<WallpaperSurface>(preview).appearance;
        final cropButton = mobile
            ? find.byTooltip(l.photoCrop)
            : find.text(l.photoCrop);
        final apply = find.text(l.wallpaperApply);
        if (mobile) {
          expect(tester.getSize(preview), size);
          expect(find.byType(BottomSheet), findsNothing);
          expect(find.byType(MessageBubble), findsNWidgets(2));
          expect(
            tester.widget<MessageBubble>(find.byType(MessageBubble).last).text,
            l.wallpaperPositionHint,
          );
          await tap(find.byTooltip(l.moreOptions));
        }
        await tap(find.text(l.wallpaperPlain));
        expect(draft().wallpaper, Wallpaper.none);
        expect(draft().imageKey, initial.imageKey);
        if (!mobile) expect(find.byType(ChoiceChip), findsNWidgets(2));
        expect(cropButton, findsNothing);
        await tap(find.text(l.wallpaperCustom));
        expect(draft().wallpaper, Wallpaper.custom);
        if (mobile) {
          final point = tester.getCenter(preview) - const Offset(0, 100);
          await tester.dragFrom(point, const Offset(-80, 0));
          await tester.pumpAndSettle();
          final moved = draft().crop;
          expect(moved.center.dx, greaterThan(.5));
          expect(moved.height, closeTo(1, .001));
          expect(moved.width * 2, closeTo(size.aspectRatio, .001));
          final left = await tester.startGesture(point - const Offset(20, 0));
          final right = await tester.startGesture(point + const Offset(20, 0));
          for (var i = 0; i < 5; i++) {
            await left.moveBy(const Offset(-10, 0));
            await right.moveBy(const Offset(10, 0));
            await tester.pump();
          }
          await left.up();
          await right.up();
          await tester.pumpAndSettle();
          final zoomed = draft().crop;
          expect(zoomed.width, lessThan(moved.width));
          expect(zoomed.height, lessThan(moved.height));
          await tester.dragFrom(point, const Offset(10000, 10000));
          await tester.pumpAndSettle();
          expect(draft().crop.topLeft.distance, lessThan(1e-9));
          final draftBeforeCrop = draft().crop;
          await tap(cropButton);
          final frame = find.byType(CropSelection);
          expect(tester.widget<CropSelection>(frame).onReframe, isNotNull);
          expect(
            tester.widget<CropSelection>(frame).selection,
            draftBeforeCrop,
          );
          await tap(find.text(l.reset));
          await tap(find.text(l.photoCrop));
          expect(draft().crop, CropSelection.full);
          await tap(find.text(l.wallpaperBlur));
        }
        Future<void> changeSlider(int divisions) async {
          final slider = find.byWidgetPredicate(
            (w) => w is Slider && w.divisions == divisions,
          );
          await tester.ensureVisible(slider);
          await tester.pumpAndSettle();
          await tester.drag(slider, const Offset(120, 0));
          await tester.pumpAndSettle();
        }

        await changeSlider(ChatAppearance.maxBlur.toInt());
        expect(draft().blur, greaterThan(0));
        if (mobile) await tap(find.text(l.wallpaperFilter));
        await tap(find.text(l.wallpaperCool));
        await changeSlider(100);
        expect(draft().filter, WallpaperFilter.cool);
        expect(draft().strength, greaterThan(.5));
        expect(
          find.descendant(of: preview, matching: find.byType(ImageFiltered)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: preview, matching: find.byType(ColorFiltered)),
          findsOneWidget,
        );
        if (!mobile) {
          final samples = find.byType(MessageBubble);
          final messages = tester.widgetList<MessageBubble>(samples);
          expect(messages.map((m) => (m.side, m.text)), [
            (BubbleSide.incoming, l.wallpaperSampleIncoming),
            (BubbleSide.outgoing, l.wallpaperSampleOutgoing),
          ]);
          final canvas = tester.getRect(preview);
          for (final message in messages) {
            final rect = tester.getRect(find.byWidget(message));
            expect(canvas.intersect(rect), rect);
          }
          for (final type in [WallpaperSurface, ImageFiltered, ColorFiltered]) {
            expect(
              find.ancestor(of: samples, matching: find.byType(type)),
              findsNothing,
            );
          }
        }
        expect(
          await db.preferencesDao.getString(prefChatWallpaperKey),
          initial.toPreference(),
        );
        if (mobile) await tap(find.text(l.wallpaperFilter).last);
        await tap(cropButton);
        final wheel = find.byType(CropRotationWheel);
        var angle = 0.0;
        if (mobile) {
          await tap(find.byTooltip(l.photoRotate));
          await tester.drag(wheel, const Offset(-48, 0));
          await tester.pumpAndSettle();
          angle = tester.widget<CropRotationWheel>(wheel).angle;
          expect(angle, greaterThan(0));
        }
        final frame = find.byType(CropSelection);
        await tester.dragFrom(
          tester.getTopLeft(frame) + const Offset(2, 2),
          const Offset(60, 30),
        );
        await tester.pumpAndSettle();
        final crop = tester.widget<CropSelection>(frame).selection;
        expect(crop.left, greaterThan(0));
        expect(crop.top, greaterThan(0));
        if (mobile) {
          expect(find.byType(WallpaperSurface), findsNothing);
          expect(find.byType(BottomSheet), findsNothing);
        } else {
          final live = tester.widget<WallpaperSurface>(
            find.byType(WallpaperSurface).last,
          );
          expect(live.appearance.crop, crop);
          expect(live.bytes, same(bytes));
        }
        expect(
          find.ancestor(of: frame, matching: find.byType(ImageFiltered)),
          findsNothing,
        );
        expect(
          find.ancestor(of: frame, matching: find.byType(ColorFiltered)),
          findsNothing,
        );
        await tap(find.text(mobile ? l.photoCrop : l.photoApply));
        expect(tester.widget<WallpaperSurface>(preview).appearance.crop, crop);
        final align = tester.widget<Align>(
          find.descendant(of: preview, matching: find.byType(Align)),
        );
        expect(align.widthFactor, crop.width);
        expect(align.heightFactor, crop.height);
        if (mobile) {
          // The tilted selection need not touch the unrotated image edges.
          // Check the actual clip within the oriented photo instead.
          final canvas = tester.getRect(
            find.descendant(of: preview, matching: find.byType(Image)),
          );
          final clip = tester.getRect(find.byWidget(align));
          expect(
            clip,
            rectMoreOrLessEquals(
              Rect.fromLTWH(
                canvas.left + crop.left * canvas.width,
                canvas.top + crop.top * canvas.height,
                crop.width * canvas.width,
                crop.height * canvas.height,
              ),
            ),
          );
        } else {
          final offset = align.alignment.resolve(TextDirection.ltr);
          expect(offset.x, closeTo(1, 1e-9));
          expect(offset.y, closeTo(1, 1e-9));
        }
        expect(
          await db.preferencesDao.getString(prefChatWallpaperKey),
          initial.toPreference(),
        );
        await tap(apply);
        final stored = ChatAppearance.fromPreference(
          (await db.preferencesDao.getString(prefChatWallpaperKey))!,
        );
        expect(stored.imageKey, initial.imageKey);
        expect(stored.crop, crop);
        expect(stored.transform.angle, angle);
        expect(stored.transform.turns, mobile ? 3 : 0);
        expect(stored.filter, WallpaperFilter.cool);
        expect(stored.strength, greaterThan(.5));
        await tap(entry);
        await tap(cropButton);
        if (mobile) {
          expect(tester.widget<CropRotationWheel>(wheel).angle, angle);
        }
        expect(tester.widget<CropSelection>(frame).selection, crop);
        await tap(find.text(l.reset).last);
        expect(
          tester.widget<CropSelection>(frame).selection,
          CropSelection.full,
        );
        await tap(find.text(l.cancel).last);
        expect(tester.widget<WallpaperSurface>(preview).appearance.crop, crop);
        expect(draft().transform.angle, angle);
        if (!mobile) {
          await tap(cropButton);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(frame, findsNothing);
          expect(draft().crop, crop);
          await tap(find.text(l.wallpaperPlain));
          await tap(find.text(l.cancel));
          expect(
            await db.preferencesDao.getString(prefChatWallpaperKey),
            stored.toPreference(),
          );
          await tap(entry);
          expect(draft().toPreference(), stored.toPreference());
        }
        if (mobile) await tap(find.byTooltip(l.moreOptions));
        await tap(find.text(l.reset));
        await tap(apply);
        final reset = ChatAppearance.fromPreference(
          (await db.preferencesDao.getString(prefChatWallpaperKey))!,
        );
        expect(reset.wallpaper, Wallpaper.none);
        expect(reset.imageKey, initial.imageKey);
        expect(reset.crop, CropSelection.full);
        expect(reset.transform.isIdentity, isTrue);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}
