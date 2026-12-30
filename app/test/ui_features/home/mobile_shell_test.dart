// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/home/mobile_shell.dart';
import 'package:resonchat/ui_features/home/rail_frame.dart';

Widget wrap(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  home: child,
);

void main() {
  testWidgets(
    'mobile details sit beside the tonal list pane and fill compact screens',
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
      expect(tester.getRect(detail), const Rect.fromLTRB(360, 0, 960, 700));
      tester.view.physicalSize = const Size(390, 700);
      await tester.pumpAndSettle();
      expect(tester.element(detail), same(element));
      expect(tester.getRect(detail), const Rect.fromLTRB(0, 0, 390, 700));
    },
  );

  testWidgets('the rail and content form an inverse rounded shell', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hasXmppProvider.overrideWithValue(false),
          spaceSessionsProvider.overrideWithValue([]),
        ],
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

    final scheme = AppThemeTokens.light().colorScheme;
    final materials = tester.widgetList<Material>(
      find.descendant(
        of: find.byType(RailFrame),
        matching: find.byType(Material),
      ),
    );
    expect(
      materials.any((m) => m.color == scheme.surfaceContainerHighest),
      isTrue,
    );
    expect(
      materials.any(
        (m) => m.borderRadius == BorderRadius.circular(AppDimens.cardRadius),
      ),
      isTrue,
    );
    expect(
      tester
          .widget<NavigationRail>(find.byType(NavigationRail))
          .backgroundColor,
      Colors.transparent,
    );
  });
}
