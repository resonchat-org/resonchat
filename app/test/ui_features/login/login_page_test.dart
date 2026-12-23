// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/login/login_page.dart';

void main() {
  testWidgets('both protocols allow an empty host and localize the form', (
    tester,
  ) async {
    Future<void> show(String language) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: Locale(language),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const LoginPage(addAccountMode: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final fields = find.byType(TextField);
    bool canConnect() =>
        tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed !=
        null;
    await show('zh');
    expect(
      tester.widget<TextField>(fields.first).decoration?.hintText,
      'alice@example.org',
    );
    expect(find.text('主机（可选）'), findsOneWidget);
    await tester.enterText(fields.first, 'alice@example.org');
    await tester.enterText(fields.at(1), 'password');
    await tester.pump();
    expect(canConnect(), isTrue);

    await tester.tap(find.text('Matrix'));
    await tester.pumpAndSettle();
    expect(find.text('Matrix 用户 ID'), findsOneWidget);
    expect(find.text('主机（可选）'), findsOneWidget);
    await tester.enterText(fields.first, '@alice:example.org');
    await tester.enterText(fields.at(1), 'password');
    await tester.pump();
    expect(canConnect(), isTrue);

    await tester.enterText(fields.last, 'http://example.org');
    await tester.pumpAndSettle();
    expect(canConnect(), isFalse);
    expect(find.textContaining('请输入有效的 HTTPS'), findsOneWidget);
    expect(
      tester.widget<TextField>(fields.last).decoration?.helperText,
      isNull,
    );
    await show('en');
    expect(find.text('Add account'), findsOneWidget);
    expect(find.text('Matrix user ID'), findsOneWidget);
    expect(find.text('Host (optional)'), findsOneWidget);
    await tester.enterText(fields.last, '');
    await tester.pump();
    expect(canConnect(), isTrue);
  });

  testWidgets(
    'registration follows the selected protocol and previews the full address',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: LoginPage(addAccountMode: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final matrix in [false, true]) {
        if (matrix) {
          await tester.tap(find.text('Matrix'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Create account'));
        await tester.pumpAndSettle();
        final fields = find.byType(TextField);
        expect(fields, findsNWidgets(5));
        await tester.enterText(fields.first, 'example.org');
        await tester.enterText(fields.at(1), 'alice');
        await tester.enterText(fields.at(2), 'secret');
        await tester.enterText(fields.at(3), 'different');
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            matrix ? '@alice:example.org' : 'alice@example.org',
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
          isNull,
        );
        await tester.enterText(fields.at(3), 'secret');
        await tester.pumpAndSettle();
        expect(
          tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
          isNotNull,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    },
  );
}
