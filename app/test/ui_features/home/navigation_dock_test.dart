// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/home/navigation_dock.dart';

void main() {
  testWidgets('mobile dock fits phone width, shows badge and selects tabs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: NavigationDock(
                  selectedIndex: 0,
                  onSelected: (i) => selected = i,
                  destinations: const [
                    NavigationDockDestination(
                      icon: Icons.chat_bubble,
                      label: 'Chats',
                      badge: 123,
                    ),
                    NavigationDockDestination(
                      icon: Icons.people,
                      label: 'Contacts',
                    ),
                    NavigationDockDestination(icon: Icons.person, label: 'Me'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('99+'), findsOneWidget);
    expect(tester.getSemantics(find.text('Chats')).value, '123');
    expect(find.text('Chats'), findsOneWidget);
    expect(find.byType(NavigationDock), findsOneWidget);
    await tester.drag(find.text('Me'), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(selected, 0);

    await tester.tap(find.text('Contacts'));
    await tester.pumpAndSettle();
    expect(selected, 1);
  });
}
