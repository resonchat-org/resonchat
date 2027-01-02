// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_core/windows/window_entrance.dart';

void main() {
  late DesktopWindowsState windows;
  late AppLocalizations l;
  final editor = find.byKey(const ValueKey('composer'));

  Future<void> mount(WidgetTester tester, {bool reducedMotion = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: reducedMotion),
          child: ShellOverlay(child: DesktopWindows(child: child!)),
        ),
        home: const Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: SizedBox(
              width: 240,
              child: TextField(key: ValueKey('composer')),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    windows = tester.state(find.byType(DesktopWindows));
    l = windows.context.l10n;
  }

  for (final reducedMotion in [false, true]) {
    testWidgets('new task window entrance (reduced motion: $reducedMotion)', (
      tester,
    ) async {
      await mount(tester, reducedMotion: reducedMotion);
      windows.showTask(
        DesktopTask.settings,
        (_) => const Text('settings body'),
      );
      await tester.pump();
      final opacity = find
          .descendant(
            of: find.byType(WindowEntrance),
            matching: find.byType(Opacity),
          )
          .first;
      expect(tester.widget<Opacity>(opacity).opacity, reducedMotion ? 1 : 0);
      await tester.pumpAndSettle();
      expect(tester.widget<Opacity>(opacity).opacity, 1);
      expect(find.text('settings body').hitTestable(), findsOneWidget);
    });
  }

  testWidgets(
    'movable and resizable task fits the viewport and blocks workspace input',
    (tester) async {
      await mount(tester);
      await tester.enterText(editor, 'draft');
      windows.showTask(
        DesktopTask.settings,
        (_) => const Scaffold(body: Text('settings body')),
      );
      await tester.pumpAndSettle();
      void checkCloseButton() {
        final frame = tester.getRect(find.byType(Scaffold).last);
        final button = tester.getRect(find.byType(IconButton));
        final shape =
            tester.widget<Dialog>(find.byType(Dialog)).shape!
                as RoundedRectangleBorder;
        final radius = shape.borderRadius.resolve(TextDirection.ltr).topRight.x;
        expect(radius, lessThanOrEqualTo(28));
        expect(frame.right - button.right, greaterThanOrEqualTo(8));
      }

      checkCloseButton();
      final title = find.text(l.settings);
      final body = find.byType(Scaffold).last;
      final before = tester.getRect(body);
      await tester.drag(title, const Offset(100, 60));
      await tester.pumpAndSettle();
      final moved = before.shift(const Offset(100, 60));
      expect(tester.getRect(body), moved);
      await tester.dragFrom(moved.bottomRight, const Offset(55, 35));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(body),
        Rect.fromPoints(
          moved.topLeft,
          moved.bottomRight + const Offset(55, 35),
        ),
      );
      await tester.dragFrom(moved.centerLeft, const Offset(50, 0));
      await tester.pumpAndSettle();
      expect(tester.getRect(body).left, moved.left + 50);
      expect(find.byType(IconButton), findsOneWidget);
      expect(
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .widget
            .focusNode
            .hasFocus,
        isFalse,
      );
      tester.view.physicalSize = const Size(460, 360);
      await tester.pumpAndSettle();
      checkCloseButton();
      expect(tester.getRect(body).right, lessThanOrEqualTo(460));
      expect(tester.getRect(body).bottom, lessThanOrEqualTo(360));
      await tester.tapAt(tester.getBottomLeft(editor) + const Offset(6, -6));
      await tester.pumpAndSettle();
      expect(find.text('draft'), findsOneWidget);
      expect(find.text('settings body'), findsNothing);
    },
  );

  testWidgets('dismiss only the foreground task and preserve its parent', (
    tester,
  ) async {
    await mount(tester);
    final closed = windows.showTask(
      DesktopTask.settings,
      (context) => Scaffold(
        body: Center(
          child: FilledButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Confirm'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('OK'),
                  ),
                ],
              ),
            ),
            child: const Text('open local dialog'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    windows.showTask(
      DesktopTask.pending,
      (_) => const Scaffold(body: Text('pending body')),
    );
    await tester.pumpAndSettle();
    expect(find.text(l.pendingRequests), findsOneWidget);
    expect(find.byTooltip(l.close), findsNWidgets(2));
    final parent = find.text(l.settings);
    final child = find.text(l.pendingRequests);
    final original = tester.getCenter(parent);
    final start = tester.getCenter(child);
    await tester.drag(child, const Offset(120, 50));
    await tester.pumpAndSettle();
    expect(tester.getCenter(child), isNot(start));
    expect(tester.getCenter(parent), original);
    expect(parent.hitTestable(), findsNothing);
    await tester.tap(find.byTooltip(l.close).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('open local dialog'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Confirm'), findsNothing);
    expect(find.text(l.settings), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(l.settings), findsOneWidget);
    await tester.tap(find.byTooltip(l.close));
    await tester.pumpAndSettle();
    expect(find.text(l.settings), findsNothing);
    await closed;
  });

  testWidgets('child close restores keyboard control to the parent', (
    tester,
  ) async {
    await mount(tester);
    final closed = windows.showTask(
      DesktopTask.settings,
      (_) => const Text('parent'),
    );
    await tester.pumpAndSettle();
    expect(
      windows.showTask(DesktopTask.settings, (_) => const Text('duplicate')),
      same(closed),
    );
    final child = windows.showTask(
      DesktopTask.automation,
      (_) => const Text('child'),
    );
    await tester.pumpAndSettle();
    expect(find.text(l.automatedSending), findsOneWidget);
    DesktopWindows.close(tester.element(find.text('child')));
    await tester.pumpAndSettle();
    await child;
    expect(find.text('parent'), findsOneWidget);
    expect(
      Navigator.of(tester.element(find.text('parent'))).focusNode.hasFocus,
      isTrue,
    );
    await tester.tap(find.byTooltip(l.close));
    await tester.pumpAndSettle();
    expect(find.text('parent'), findsNothing);
    await closed;
  });

  testWidgets('task windows with different content can stack', (tester) async {
    await mount(tester);
    final first = windows.showTask(
      DesktopTask.pending,
      (_) => const Text('first pending'),
      reuseExisting: false,
    );
    final second = windows.showTask(
      DesktopTask.pending,
      (_) => const Text('second pending'),
      reuseExisting: false,
    );
    await tester.pumpAndSettle();
    expect(find.text('first pending'), findsOneWidget);
    expect(find.text('second pending').hitTestable(), findsOneWidget);
    expect(find.text('first pending').hitTestable(), findsNothing);
    await tester.tap(find.byTooltip(l.close).hitTestable());
    await tester.pumpAndSettle();
    await second;
    expect(find.text('second pending'), findsNothing);
    expect(find.text('first pending').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip(l.close).hitTestable());
    await tester.pumpAndSettle();
    await first;
  });

  testWidgets('opening a chat releases the whole modal stack', (tester) async {
    await mount(tester);
    final first = windows.showTask(
      DesktopTask.settings,
      (_) => const Text('parent'),
    );
    final second = windows.showTask(
      DesktopTask.automation,
      (_) => const Text('child'),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.text('child'));
    expect(DesktopWindows.containsTask(context), isTrue);
    expect(windows.revealWorkspace(Navigator.of(context)), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await Future.wait([first, second]);
  });
}
