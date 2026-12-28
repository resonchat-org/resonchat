// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/mobile_tabs.dart';

class _Matrix extends Fake implements MatrixSession {}

void main() {
  for (final tab in [MobileTab.blogs, MobileTab.spaces]) {
    testWidgets(
      'removing the last account removes only the covered ${tab.path} route',
      (tester) async {
        final container = ProviderContainer(
          overrides: [
            hasXmppProvider.overrideWithValue(tab == MobileTab.blogs),
            spaceSessionsProvider.overrideWithValue([
              if (tab == MobileTab.spaces) _Matrix(),
            ]),
          ],
        );
        addTearDown(container.dispose);
        final nav = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              navigatorKey: nav,
              home: const Scaffold(body: Text('Home')),
              routes: {
                tab.path: (_) =>
                    AccountTab(tab, child: const Scaffold(body: Text('Tab'))),
                '/settings': (_) => const Scaffold(body: Text('Settings')),
              },
            ),
          ),
        );
        nav.currentState!.pushNamed(tab.path);
        await tester.pumpAndSettle();
        expect(find.text('Tab'), findsOneWidget);
        nav.currentState!.pushNamed('/settings');
        await tester.pumpAndSettle();
        container.updateOverrides([
          hasXmppProvider.overrideWithValue(false),
          spaceSessionsProvider.overrideWithValue([]),
        ]);
        await tester.pumpAndSettle();
        expect(find.text('Settings'), findsOneWidget);
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.text('Home'), findsOneWidget);
        expect(nav.currentState!.canPop(), isFalse);
      },
    );
  }
}
