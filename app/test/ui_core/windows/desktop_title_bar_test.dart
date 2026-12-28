// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_title_bar.dart';

void main() {
  testWidgets('compact Linux title bar drives the window channel', (
    tester,
  ) async {
    final calls = <String>[];
    final edges = <int>[];
    var maximized = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('org.resonchat.resonchat/window'),
          (call) async {
            calls.add(call.method);
            if (call.method == 'beginResizeDrag') {
              edges.add(call.arguments as int);
            }
            if (call.method == 'toggleMaximize') {
              maximized = !maximized;
              return maximized;
            }
            if (call.method == 'isMaximized') return maximized;
            return null;
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('org.resonchat.resonchat/window'),
            null,
          ),
    );

    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => DesktopTitleBar(child: child!),
        home: const Scaffold(body: Text('content')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ResonChat'), findsOneWidget);
    expect(tester.getSize(find.byType(Scaffold)).height, 600 - 38);

    for (final point in const [
      Offset(1, 300),
      Offset(799, 300),
      Offset(400, 1),
      Offset(400, 599),
      Offset(799, 599),
    ]) {
      await tester.tapAt(point);
    }
    expect(edges, [3, 4, 1, 6, 7]);
    await tester.tap(find.byIcon(Icons.remove));
    await tester.tap(find.byIcon(Icons.crop_square_rounded));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.filter_none_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.drag(find.text('ResonChat'), const Offset(40, 20));
    await tester.pumpAndSettle();

    expect(calls, containsAll(['isMaximized', 'minimize', 'toggleMaximize']));
    expect(calls.where((m) => m == 'toggleMaximize'), hasLength(1));
    expect(calls, contains('close'));
    expect(calls, contains('beginMoveDrag'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'tiling desktops skip the custom title bar and its height inset',
    (tester) async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('org.resonchat.resonchat/window'),
            (call) async {
              calls.add(call.method);
              return null;
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('org.resonchat.resonchat/window'),
              null,
            ),
      );
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              DesktopTitleBar(hideForTiling: true, child: child!),
          home: const Scaffold(body: Text('content')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ResonChat'), findsNothing);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(tester.getSize(find.byType(Scaffold)).height, 600);
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
