// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/shell_chrome.dart';
import 'package:resonchat/ui_core/navigation/mobile_tab_route.dart';
import 'package:resonchat/ui_core/theme/motion.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'mobile tabs keep headers still through push, replace and pop, reduced=$reduced',
      (tester) async {
        final key = GlobalKey<NavigatorState>();
        final observer = ShellChrome();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: key,
            navigatorObservers: [observer],
            initialRoute: '/chats',
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
            onGenerateRoute: (settings) {
              final name = settings.name!;
              if (!MobileTabRoute.paths.contains(name)) return null;
              return MobileTabRoute(
                settings: settings,
                builder: (_) => Scaffold(
                  appBar: AppBar(
                    automaticallyImplyLeading: false,
                    title: Text('title $name'),
                  ),
                  body: Column(
                    children: [
                      Text('search $name'),
                      Expanded(
                        child: MobileTabBody(
                          child: Center(child: Text('list $name')),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
        await tester.pumpAndSettle();
        final nav = key.currentState!;
        double x(String text) => tester.getCenter(find.text(text)).dx;
        final center = x('list /chats');
        Future<void> check(
          String from,
          String to,
          int direction, {
          bool back = false,
        }) async {
          await tester.pump();
          await tester.pump(
            (back ? kPageReverseTransitionDuration : kPageTransitionDuration) ~/
                2,
          );
          expect(x('search $to'), center);
          if (!reduced) {
            final oldX = x('list $from');
            final newX = x('list $to');
            expect((newX - center) * direction, greaterThan(0));
            expect((oldX - center) * direction, lessThan(0));
            expect((newX - oldX) * direction, closeTo(center * 2, 1));
          } else {
            expect(x('list $to'), center);
          }
          await tester.pumpAndSettle();
          expect(x('list $to'), center);
          expect(tester.takeException(), isNull);
        }

        nav.pushNamed('/me');
        await check('/chats', '/me', 1);
        nav.pushReplacementNamed('/contacts');
        await check('/me', '/contacts', -1);
        nav.pop();
        await check('/contacts', '/chats', -1, back: true);

        nav.pushNamed('/contacts');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        nav.pushReplacementNamed('/spaces');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        nav.pushReplacementNamed('/me');
        await tester.pumpAndSettle();
        expect(x('list /me'), center);
        expect(tester.takeException(), isNull);
        nav.pop();
        await tester.pumpAndSettle();
        expect(x('list /chats'), center);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
