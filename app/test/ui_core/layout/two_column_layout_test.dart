// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Split layout: conversation nested inset in the list tray (left-edge
// radius without a border), not dual cards and not stretched flush.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/mobile_shell.dart';
import 'package:resonchat/ui_core/layout/rail_frame.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

Widget wrap(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  home: child,
);

void main() {
  testWidgets('drag, clamp on resize and reset the desktop list', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrap(
        const Scaffold(
          body: TwoColumnLayout(
            resizable: true,
            list: SizedBox(),
            detail: SizedBox(),
          ),
        ),
      ),
    );
    final divider = find.byKey(const ValueKey('workspace-divider'));
    double width() => tester.getTopLeft(divider).dx;
    expect(width(), 320);
    await tester.drag(divider, const Offset(100, 0));
    await tester.pumpAndSettle();
    final preferred = width();
    expect(preferred, greaterThan(360));
    tester.view.physicalSize = const Size(720, 800);
    await tester.pumpAndSettle();
    expect(width(), closeTo(720 * .44, .1));
    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpAndSettle();
    expect(width(), preferred);
    await tester.tap(divider);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(divider);
    await tester.pumpAndSettle();
    expect(width(), 320);
  });

  testWidgets('the conversation is nested inset in the list tray', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrap(
        Scaffold(
          body: TwoColumnLayout(
            list: const ColoredBox(color: Colors.white),
            detail: const ColoredBox(color: Colors.blueGrey),
          ),
        ),
      ),
    );

    expect(find.byType(VerticalDivider), findsNothing);
    expect(find.byType(DetailPane), findsOneWidget);

    final pane = find.byType(DetailPane);
    final clip = find.descendant(of: pane, matching: find.byType(ClipRRect));
    expect(
      tester.widget<ClipRRect>(clip).borderRadius,
      BorderRadius.circular(kSplitContentRadius),
    );
    expect(
      find.descendant(of: pane, matching: find.byType(DecoratedBox)),
      findsNothing,
    );
    expect(tester.getRect(clip), const Rect.fromLTRB(320, 10, 1190, 790));
  });

  testWidgets(
    'mobile details share the inset on wide screens and fill compact screens',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 700);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrap(
          const MobileColumns(
            list: SizedBox(),
            detail: SizedBox(key: ValueKey('detail-content')),
          ),
        ),
      );
      final detail = find.byKey(const ValueKey('detail-content'));
      final element = tester.element(detail);
      expect(tester.getRect(detail), const Rect.fromLTRB(370, 10, 950, 690));
      tester.view.physicalSize = const Size(390, 700);
      await tester.pumpAndSettle();
      expect(tester.element(detail), same(element));
      expect(tester.getRect(detail), const Rect.fromLTRB(0, 0, 390, 700));
    },
  );

  testWidgets('the main content keeps a left-edge radius beside the rail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: wrap(
          RailFrame(
            tab: 0,
            onSelect: (_) {},
            navigatorKey: GlobalKey<NavigatorState>(),
            child: const ColoredBox(color: Colors.white),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(VerticalDivider), findsNothing);
    expect(find.byType(DetailPane), findsNothing);

    const radius = BorderRadius.only(
      topLeft: Radius.circular(kSplitContentRadius),
      bottomLeft: Radius.circular(kSplitContentRadius),
    );
    expect(
      tester
          .widgetList<ClipRRect>(find.byType(ClipRRect))
          .where((c) => c.borderRadius == radius),
      isNotEmpty,
    );
  });

  testWidgets('the list tray is deeper than the page background', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      late Color tray;
      late Color page;
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(brightness),
          theme: brightness == Brightness.light
              ? AppThemeTokens.light()
              : AppThemeTokens.dark(),
          home: Builder(
            builder: (context) {
              tray = listTrayColorOf(context);
              page = context.appColors.pageBackground;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(tray, isNot(page));
      if (brightness == Brightness.light) {
        expect(tray.computeLuminance(), lessThan(page.computeLuminance()));
      } else {
        expect(tray.computeLuminance(), greaterThan(page.computeLuminance()));
      }
    }
  });
}
