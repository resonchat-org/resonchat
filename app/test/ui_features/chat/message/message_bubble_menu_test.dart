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

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_core/windows/window_frame.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/chat/message/quoted_transcript.dart';

Widget wrap(Widget child, {bool dark = false, bool windows = false}) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      builder: windows
          ? (context, child) =>
                ShellOverlay(child: DesktopWindows(child: child!))
          : null,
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
  const transcript =
      '2026-12-01 09:15 - A very long sender name:\n'
      '> First line\n> Second line\n\n'
      '2026-12-01 09:17 - Bob:\n> Hello\n\n'
      '2026-12-01 09:18 - Carol:\n> Yes\n\n'
      '2026-12-01 09:20 - Dave:\n> Last entry';

  for (final desktop in [false, true]) {
    testWidgets(
      'merged forward opens all groups on ${desktop ? 'desktop' : 'mobile'}',
      (tester) async {
        if (desktop) {
          useDesktop(tester);
        } else {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 700);
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        var menus = 0;
        var selections = 0;
        await tester.pumpWidget(
          wrap(
            MessageBubble(
              text: transcript,
              time: DateTime(2026, 12, 1, 10, 25),
              side: desktop ? BubbleSide.incoming : BubbleSide.outgoing,
              reserveAvatarGutter: true,
              onMenu: (_, {pointer}) => menus++,
              onLongSelect: () => selections++,
            ),
            dark: !desktop,
          ),
        );
        final title = find.text('转发的聊天记录');
        expect(title, findsOneWidget);
        expect(find.text('10:25'), findsOneWidget);
        expect(find.text('2026-12-01 09:15'), findsNothing);
        expect(find.text('First line Second line'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Hello')).dx,
          tester.getTopLeft(find.text('Yes')).dx,
        );
        expect(find.text('Carol'), findsOneWidget);
        expect(find.text('Last entry'), findsNothing);
        if (desktop) {
          await tester.tap(
            title,
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          expect(menus, 1);
        } else {
          await tester.longPress(title);
          expect(selections, 1);
        }
        await tester.tap(find.text('Hello'));
        await tester.pumpAndSettle();
        expect(menus, desktop ? 1 : 0);
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(desktop ? Dialog : AppBar), findsOneWidget);
        expect(find.text('2026-12-01 09:15'), findsOneWidget);
        expect(find.text('First line\nSecond line'), findsOneWidget);
        expect(find.text('Last entry'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'nested forwards open and return one layer at a time on ${desktop ? 'desktop' : 'mobile'}',
      (tester) async {
        if (desktop) useDesktop(tester);
        String layer(String body, int hour) =>
            '2026-12-01 $hour:00 - Alex:\n${quoteMessageBody(body)}\n'
            '2026-12-01 $hour:01 - Bob:\n> Note $hour';
        await tester.pumpWidget(
          wrap(
            MessageBubble(
              text: layer(layer(transcript, 10), 11),
              time: DateTime(2026, 12, 1, 12),
              side: BubbleSide.incoming,
            ),
          ),
        );
        expect(find.text('[聊天记录]'), findsOneWidget);
        for (final time in ['11:00', '10:00', '09:15']) {
          await tester.tap(find.byIcon(Icons.chevron_right).hitTestable());
          await tester.pumpAndSettle();
          expect(find.text('2026-12-01 $time').hitTestable(), findsOneWidget);
          expect(find.byType(BottomSheet), findsNothing);
        }
        expect(find.text('Last entry').hitTestable(), findsOneWidget);
        for (final time in ['10:00', '11:00', '12:00']) {
          if (desktop) {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else {
            await tester.tap(find.byType(BackButton));
          }
          await tester.pumpAndSettle();
          expect(
            find
                .text(time == '12:00' ? time : '2026-12-01 $time')
                .hitTestable(),
            findsOneWidget,
          );
        }
      },
    );
  }

  testWidgets('desktop merged forward opens in a draggable window', (
    tester,
  ) async {
    useDesktop(tester);
    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: transcript,
          time: DateTime(2026, 12, 1, 10, 25),
          side: BubbleSide.incoming,
        ),
        windows: true,
      ),
    );
    await tester.tap(find.text('转发的聊天记录'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskWindowDragArea), findsOneWidget);
    final window = find.byType(Dialog);
    final before = tester.getRect(window);
    final title = find.descendant(
      of: find.byType(TaskWindowDragArea),
      matching: find.text('转发的聊天记录'),
    );
    await tester.drag(title, const Offset(90, 45));
    await tester.pumpAndSettle();
    expect(tester.getRect(window), before.shift(const Offset(90, 45)));
  });

  testWidgets('desktop nested forwards stack their windows', (tester) async {
    useDesktop(tester);
    String layer(String body, int hour) =>
        '2026-12-01 $hour:00 - Alex:\n${quoteMessageBody(body)}\n'
        '2026-12-01 $hour:01 - Bob:\n> Note $hour';
    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: layer(layer(transcript, 10), 11),
          time: DateTime(2026, 12, 1, 12),
          side: BubbleSide.incoming,
        ),
        windows: true,
      ),
    );
    for (var opened = 1; opened <= 3; opened++) {
      await tester.tap(find.byIcon(Icons.chevron_right).hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(TaskWindowDragArea), findsNWidgets(opened));
    }
    expect(find.text('Last entry').hitTestable(), findsOneWidget);
  });

  testWidgets('keyboard opens and dismisses a long merged transcript', (
    tester,
  ) async {
    useDesktop(tester);
    final entries = List.generate(
      50,
      (i) => '2026-12-01 09:15 - User $i:\n> Entry $i',
    );
    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: entries.join('\n\n'),
          time: DateTime(2026),
          side: BubbleSide.incoming,
        ),
      ),
    );
    expect(
      tester.getSemantics(find.text('转发的聊天记录')),
      isSemantics(isButton: true, hasTapAction: true),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    final last = find.text('Entry 49');
    expect(last, findsNothing);
    await tester.scrollUntilVisible(last, 400);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('merged preview leaves selection and retry taps to the bubble', (
    tester,
  ) async {
    var menus = 0;
    var toggles = 0;
    for (final selecting in [true, false]) {
      await tester.pumpWidget(
        wrap(
          MessageBubble(
            text: '2026-12-01 09:15 - Alice:\n> one\n> two',
            time: DateTime(2026),
            side: BubbleSide.outgoing,
            sendStatus: selecting
                ? MessageSendStatus.send
                : MessageSendStatus.sendFailed,
            selectionMode: selecting,
            onMenu: (_, {pointer}) => menus++,
            onTap: selecting ? () => toggles++ : null,
          ),
        ),
      );
      await tester.tap(find.text('转发的聊天记录'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(toggles, 1);
      expect(menus, selecting ? 0 : 1);
    }
  });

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
