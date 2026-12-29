// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mobile opens the message menu on tap and enters multi-select on long-press.
// Desktop keeps the right-click menu and long-press menu.

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';

Widget wrap(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  home: Scaffold(body: Center(child: child)),
);

void useDesktop(WidgetTester tester) {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets(
    'mouse drag copies only the selection and preserves the normal menu',
    (tester) async {
      useDesktop(tester);
      String? copied;
      var menus = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'] as String;
          }
          return null;
        },
      );
      await tester.pumpWidget(
        wrap(
          MessageBubble(
            text: 'hello world',
            time: DateTime(2026),
            side: BubbleSide.incoming,
            onSecondaryMenu: (_, _) => menus++,
            onSwipeReply: () => fail('mouse drag must not reply'),
          ),
        ),
      );
      final body = find.text('hello world');
      final rect = tester.getRect(body);
      final left = rect.centerLeft + const Offset(2, 0);
      final right = rect.centerRight - const Offset(2, 0);
      Future<void> rightClick(Offset point) async {
        await tester.tapAt(
          point,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
      }

      Future<void> selectAndCopy(Offset start, int end) async {
        final drag = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        final target = rect.centerLeft + Offset(rect.width * end / 11, 0);
        await drag.moveBy(Offset((target.dx - start.dx).sign * 1.5, 0));
        await drag.moveTo(target);
        await drag.up();
        await tester.pumpAndSettle();
        await rightClick(start);
        await tester.tap(find.byIcon(Icons.copy));
        await tester.pumpAndSettle();
      }

      await rightClick(left);
      expect(menus, 1);
      await selectAndCopy(left, 5);
      expect(menus, 1);
      expect(copied, 'hello');
      await rightClick(left);
      expect(menus, 2);
      await selectAndCopy(right, 6);
      expect(copied, 'world');
    },
  );

  testWidgets('mobile tap opens the menu anchored to the bubble', (
    tester,
  ) async {
    Rect? anchor;
    Offset? tapPosition;
    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: 'Hello',
          time: DateTime(2026, 10, 24),
          side: BubbleSide.incoming,
          onMenu: (rect, {pointer}) {
            anchor = rect;
            tapPosition = pointer;
          },
        ),
      ),
    );

    await tester.tap(find.text('Hello'));
    await tester.pump();

    expect(anchor, isNotNull);
    // The menu anchors to the bubble, not the full-width row: a row rect would
    // span the whole test surface and put the card in the middle of the pane.
    expect(anchor!.width, lessThan(300));
    expect(anchor!.contains(tester.getCenter(find.text('Hello'))), isTrue);
    expect(tapPosition, tester.getCenter(find.text('Hello')));
  });

  testWidgets('mobile long-press enters multi-select instead of opening menu', (
    tester,
  ) async {
    Rect? anchor;
    var selects = 0;
    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: 'Select me',
          time: DateTime(2026, 10, 24),
          side: BubbleSide.incoming,
          onMenu: (rect, {pointer}) => anchor = rect,
          onLongSelect: () => selects++,
        ),
      ),
    );

    await tester.longPress(find.text('Select me'));
    await tester.pump();

    expect(selects, 1);
    expect(anchor, isNull);
  });

  testWidgets(
    'desktop right-click uses onSecondaryMenu; long-press opens menu',
    (tester) async {
      useDesktop(tester);
      Rect? menu;
      Rect? secondary;
      Offset? secondaryPosition;
      var selects = 0;
      await tester.pumpWidget(
        wrap(
          MessageBubble(
            text: 'Select me',
            time: DateTime(2026, 10, 24),
            side: BubbleSide.incoming,
            selectionMode: true,
            onMenu: (rect, {pointer}) => menu = rect,
            onLongSelect: () => selects++,
            onSecondaryMenu: (rect, position) {
              secondary = rect;
              secondaryPosition = position;
            },
          ),
        ),
      );

      await tester.tapAt(
        tester.getCenter(find.text('Select me')),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      expect(secondary, isNotNull);
      expect(secondaryPosition, tester.getCenter(find.text('Select me')));
      expect(menu, isNull);

      secondary = null;
      secondaryPosition = null;
      await tester.longPress(find.text('Select me'));
      await tester.pump();
      expect(menu, isNotNull);
      expect(secondary, isNull);
      expect(secondaryPosition, isNull);
      expect(selects, 0);
    },
  );
}
