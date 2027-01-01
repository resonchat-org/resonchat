// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Split layout: flat tonal list pane beside a flat content canvas. Functional
// regions are separated by background tone, with no inset capsules or clips.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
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

  testWidgets(
    'desktop tabs share their preferred divider, not the temporary clamp',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.reset);
      final width = ValueNotifier<double?>(null);
      addTearDown(width.dispose);
      Widget tabs(int index) => wrap(
        WorkspaceListWidth(
          notifier: width,
          child: IndexedStack(
            index: index,
            sizing: StackFit.expand,
            children: [
              for (var i = 0; i < 2; i++)
                const TwoColumnLayout(
                  resizable: true,
                  list: SizedBox(),
                  detail: SizedBox(),
                ),
            ],
          ),
        ),
      );
      await tester.pumpWidget(tabs(0));
      final divider = find.byType(WorkspaceDivider).hitTestable();
      await tester.drag(divider, const Offset(100, 0));
      await tester.pumpAndSettle();
      final preferred = tester.getTopLeft(divider).dx;
      expect(preferred, greaterThan(320));
      await tester.pumpWidget(tabs(1));
      expect(tester.getTopLeft(divider).dx, preferred);
      tester.view.physicalSize = const Size(720, 800);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(divider).dx, closeTo(720 * .44, .1));
      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpWidget(tabs(0));
      expect(tester.getTopLeft(divider).dx, preferred);
    },
  );

  testWidgets('list and detail panes are flat tonal bands', (tester) async {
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

    final layout = find.byType(TwoColumnLayout);
    expect(
      find.descendant(of: layout, matching: find.byType(ClipRRect)),
      findsNothing,
    );
    expect(
      find.descendant(of: layout, matching: find.byType(VerticalDivider)),
      findsNothing,
    );
    final context = tester.element(layout);
    final tray = listTrayColorOf(context);
    expect(
      tester
          .widgetList<Material>(
            find.descendant(of: layout, matching: find.byType(Material)),
          )
          .any((material) => material.color == tray),
      isTrue,
    );
    expect(
      tester.getRect(find.byType(DetailPane)),
      const Rect.fromLTRB(320, 0, 1200, 800),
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
