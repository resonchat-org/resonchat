// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/login/account_type_page.dart';
import 'package:resonchat/ui_features/login/register_page.dart';
import 'package:resonchat/ui_features/login/welcome_page.dart';

void main() {
  Widget app({
    Locale locale = const Locale('en'),
    double textScale = 1,
    bool reducedMotion = false,
    ThemeMode themeMode = ThemeMode.light,
  }) {
    return ProviderScope(
      child: MaterialApp(
        locale: locale,
        theme: ThemeData(),
        darkTheme: ThemeData(brightness: Brightness.dark),
        themeMode: themeMode,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reducedMotion,
          ),
          child: child!,
        ),
        routes: {'/login': (_) => const Scaffold(body: Text('login route'))},
        home: const WelcomePage(),
      ),
    );
  }

  testWidgets('onboarding walks through all slides and opens sign-in', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Welcome to ResonChat'), findsOneWidget);
    expect(find.bySemanticsLabel('Page 1 of 3'), findsOneWidget);
    expect(
      find.widgetWithText(TextButton, 'Restore from backup'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    expect(find.text('One app, open networks'), findsOneWidget);
    expect(find.bySemanticsLabel('Page 2 of 3'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    expect(find.text('Ready when you are'), findsOneWidget);
    expect(find.bySemanticsLabel('Page 3 of 3'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Create account'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Sign in'), findsOneWidget);
    expect(
      find.widgetWithText(TextButton, 'Restore from backup'),
      findsOneWidget,
    );

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('One app, open networks'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(OutlinedButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('login route'), findsOneWidget);
  });

  testWidgets(
    'creating an account opens the network chooser and register form',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
      await tester.pumpAndSettle();

      expect(find.byType(AccountTypePage), findsOneWidget);
      expect(find.text('Choose your network'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Create an XMPP account'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilledButton, 'Create a Matrix account'),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(FilledButton, 'Create a Matrix account'),
      );
      await tester.pumpAndSettle();
      final register = tester.widget<RegisterPage>(find.byType(RegisterPage));
      expect(register.protocol, ProtocolId.matrix);
      expect(register.addAccountMode, isFalse);
      expect(find.byType(TextField), findsNWidgets(5));

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AccountTypePage), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Create an XMPP account'),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<RegisterPage>(find.byType(RegisterPage)).protocol,
        ProtocolId.xmpp,
      );
    },
  );

  for (final (size, scale, dark) in [
    (const Size(320, 700), 1.3, false),
    (const Size(1100, 760), 1.0, true),
  ]) {
    testWidgets('onboarding fits ${size.width.toInt()}dp at ${scale}x text '
        '(${dark ? 'dark' : 'light'})', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        app(
          textScale: scale,
          reducedMotion: scale > 1,
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      for (var page = 0; page < 2; page++) {
        await tester.tap(find.widgetWithText(FilledButton, 'Next'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(
        find.widgetWithText(FilledButton, 'Create account'),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, 'Sign in'), findsOneWidget);
      expect(
        find.widgetWithText(TextButton, 'Restore from backup'),
        findsOneWidget,
      );
    });
  }
}
