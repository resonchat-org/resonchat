// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/persistence/recent_emoji.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/sticker_panel.dart';

void main() {
  setUp(() {
    final db = PrefsDatabase(NativeDatabase.memory());
    installAppPrefs(db);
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

  Widget panel(ThemeData theme, List<String> picked) => MaterialApp(
    theme: theme,
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SizedBox(
        width: 340,
        height: 280,
        child: StickerPanel(
          stickers: const Stream.empty(),
          onInsert: picked.add,
          onAdd: () {},
          onSend: (_) {},
          onDelete: (_) {},
        ),
      ),
    ),
  );

  for (final theme in [AppThemeTokens.light(), AppThemeTokens.dark()]) {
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
