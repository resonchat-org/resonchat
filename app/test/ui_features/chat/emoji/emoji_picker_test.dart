// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/sticker_library.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/recent_emoji.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_panel.dart';

void main() {
  late AccountDatabase database;
  late StickerLibrary library;
  setUp(() {
    database = AccountDatabase(NativeDatabase.memory());
    library = StickerLibrary(database);
    addTearDown(database.close);
  });

  setUp(() {
    final db = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(db);
    addTearDown(db.close);
  });

  test('rapid picks are bounded, unique and independent of kaomoji', () async {
    final history = RecentEmoji.emoji;
    await Future.wait([for (var i = 0; i < 32; i++) history.remember('$i')]);
    await history.remember('30');
    final items = await history.load();
    expect(items, hasLength(history.limit));
    expect(items.take(3), ['30', '31', '29']);
    expect(items.toSet(), hasLength(items.length));
    expect(await RecentEmoji.kaomoji.load(), isEmpty);
  });

  Widget panel(ThemeData theme, List<String> picked, {double width = 340}) =>
      MaterialApp(
        theme: theme,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: 280,
            child: StickerPanel(
              library: library,
              onInsert: picked.add,
              onAdd: (_) {},
              onSend: (_) {},
            ),
          ),
        ),
      );

  for (final theme in [AppThemeTokens.light(), AppThemeTokens.dark()]) {
    for (final width in [320.0, 1200.0]) {
      testWidgets(
        'picker stays compact and shares a footer at $width in ${theme.brightness}',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
          await tester.pumpWidget(panel(theme, [], width: width));
          await tester.pumpAndSettle();
          final surface = find.byType(GlassPanel);
          final bounds = tester.getRect(surface);
          expect(bounds.width, width);
          expect(bounds.right, width);
          expect(surface, findsOneWidget);
          void checkFooter(Finder control) {
            expect(
              tester.getCenter(control).dy,
              closeTo(bounds.bottom - 8 - kMinInteractiveDimension / 2, 1),
            );
            expect(
              find.descendant(
                of: find.byType(StickerPanel),
                matching: find.byType(Divider),
              ),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
          }

          void checkCategories({required bool scrollable}) {
            final bar = find.byType(TabBar).last;
            checkFooter(bar);
            final tabs = tester.widget<TabBar>(bar);
            expect(tabs.isScrollable, scrollable);
            expect(
              (tabs.indicator! as BoxDecoration).color,
              theme.colorScheme.primary,
            );
            expect(tabs.labelColor, theme.colorScheme.onPrimary);
            if (!tabs.isScrollable) {
              expect(find.byType(Tab).last.hitTestable(), findsOneWidget);
            }
          }

          checkCategories(scrollable: width == 320);
          await tester.tap(find.text('Kaomoji'));
          await tester.pumpAndSettle();
          checkCategories(scrollable: width < 13 * kMinInteractiveDimension);
          await tester.tap(find.text('Stickers'));
          await tester.pumpAndSettle();
          checkFooter(find.text('Saved'));
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(Duration.zero);
        },
      );
    }

    testWidgets('kaomoji contrast and recent picks in ${theme.brightness}', (
      tester,
    ) async {
      final picked = <String>[];
      await tester.pumpWidget(panel(theme, picked));
      await tester.pumpAndSettle();
      await tester.tap(find.text('😀'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaomoji'));
      await tester.pumpAndSettle();
      final face = find.text('(＾▽＾)');
      final fg = tester.widget<Text>(face).style!.color!.computeLuminance();
      final bg = tester
          .widget<Material>(
            find.ancestor(of: face, matching: find.byType(Material)).first,
          )
          .color!
          .computeLuminance();
      expect(
        (fg > bg ? (fg + .05) / (bg + .05) : (bg + .05) / (fg + .05)),
        greaterThanOrEqualTo(4.5),
      );
      await tester.tap(face);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Emoji'));
      await tester.pumpAndSettle();
      expect(find.text('Recently used'), findsOneWidget);
      await tester.tap(find.text('😀'));
      await tester.tap(find.text('Kaomoji'));
      await tester.pumpAndSettle();
      expect(find.text('(｡♥‿♥｡)'), findsNothing);
      await tester.tap(face);
      await tester.pumpAndSettle();
      expect(picked, ['😀', '(＾▽＾)', '😀', '(＾▽＾)']);
    });
  }

  testWidgets(
    'picker keeps its viewport through rapid switches and category swipes',
    (tester) async {
      await tester.pumpWidget(panel(AppThemeTokens.light(), []));
      await tester.pumpAndSettle();
      final surface = find.byType(GlassPanel);
      final viewport = find.byType(TabBarView).first;
      final bounds = tester.getRect(surface);
      final body = tester.getRect(viewport);
      expect(body.width, bounds.width);
      for (final label in ['Kaomoji', 'Emoji', 'Stickers', 'Emoji']) {
        await tester.tap(find.text(label));
        await tester.pump();
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 24));
          expect(tester.getRect(surface), bounds);
          expect(tester.getRect(viewport), body);
          expect(tester.takeException(), isNull);
        }
      }
      await tester.pumpAndSettle();
      expect(find.text('😀'), findsOneWidget);
      await tester.drag(find.byType(TabBarView).last, const Offset(-280, 0));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.search), findsOneWidget);
      expect(find.text('😀'), findsNothing);
      expect(tester.getRect(viewport), body);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    },
  );

  testWidgets('search and long press insert the selected skin tone', (
    tester,
  ) async {
    final picked = <String>[];
    await tester.pumpWidget(panel(AppThemeTokens.light(), picked));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'thumbs up');
    await tester.pumpAndSettle();
    await tester.longPress(find.text('👍'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('👍🏽'));
    await tester.pumpAndSettle();
    expect(picked, ['👍🏽']);
  });
}
