// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/disguise/disguise_2048_page.dart';

Future<void> mount(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Disguise2048Page(onUnlocked: () => fail('unexpected unlock')),
    ),
  );
  await tester.pumpAndSettle();
}

List<(Key?, double?, double?)> board(WidgetTester tester) => [
  for (final tile in tester.widgetList<AnimatedPositioned>(
    find.byType(AnimatedPositioned),
  ))
    (tile.key, tile.left, tile.top),
];

void main() {
  testWidgets('desktop moves only with arrows and WASD', (tester) async {
    await mount(tester, const Size(1000, 800));
    final initial = board(tester);
    expect(initial, hasLength(2));
    for (final dx in [-100.0, 100.0]) {
      await tester.drag(
        find.byType(AspectRatio),
        Offset(dx, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(board(tester), initial);
    for (final key in [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.keyW,
      LogicalKeyboardKey.keyS,
      LogicalKeyboardKey.keyA,
      LogicalKeyboardKey.keyD,
    ]) {
      expect(await tester.sendKeyEvent(key), isTrue, reason: key.keyLabel);
      await tester.pumpAndSettle();
    }
    expect(board(tester), isNot(initial));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a second touch cannot take over a board swipe', (tester) async {
    await mount(tester, const Size(390, 800));
    final initial = board(tester);
    final center = tester.getCenter(find.byType(AspectRatio));
    // At least one horizontal direction can move the initial two tiles.
    for (final dx in [-100.0, 100.0]) {
      final first = await tester.startGesture(center);
      final second = await tester.startGesture(center + const Offset(0, 40));
      await second.cancel();
      await first.moveBy(Offset(dx, 0));
      await first.up();
      await tester.pumpAndSettle();
    }
    expect(board(tester), isNot(initial));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
