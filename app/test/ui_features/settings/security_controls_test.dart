// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/ui_features/settings/security_controls.dart';

void main() {
  testWidgets(
    'set a password and cancel or complete a switch to the board',
    (tester) async {
      final lock = AppLock.instance;
      const password = 'cherry garden on the moon';
      final desktop = defaultTargetPlatform == TargetPlatform.linux;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = desktop
          ? const Size(940, 720)
          : const Size(360, 740);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: desktop ? ThemeData.dark() : ThemeData.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(desktop ? 1 : 1.3)),
            child: child!,
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: SingleChildScrollView(child: SecurityControls()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label).last;
        await tester.ensureVisible(target);
        await tester.tap(target);
        // WebCrypto completes on the browser event loop, outside fake time.
        if (kIsWeb && label == 'Save') {
          await tester.pump(const Duration(milliseconds: 500));
          for (var i = 0; i < 100; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
          }
        }
        await tester.pumpAndSettle();
      }

      Finder method() => find.widgetWithText(ListTile, 'Unlock method');
      void expectDisabled() {
        expect(lock.enabled, isFalse);
        expect(
          tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isFalse,
        );
        expect(method(), findsNothing);
      }

      expectDisabled();
      final switchPosition = tester.getTopLeft(find.byType(SwitchListTile));
      await tap('App lock');
      expect(tester.getTopLeft(find.byType(SwitchListTile)), switchPosition);
      expect(method(), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      if (desktop && !kIsWeb) {
        expect(
          tester.getTopLeft(find.text('Unlock method').last).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(method()).dy),
        );
      }
      expect(lock.enabled, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expectDisabled();
      await tap('App lock');
      await tap('Password');
      await tap('Cancel');
      expectDisabled();
      await tap('App lock');
      await tap('Password');
      final fields = find.byType(TextField);
      await tester.enterText(fields.first, 'short');
      await tap('Save');
      expect(find.text('Use 15–128 characters.'), findsOneWidget);
      await tester.enterText(fields.first, password);
      await tap('Save');
      expect(find.text('Passwords do not match.'), findsOneWidget);
      await tester.enterText(fields.last, password);
      await tap('Save');
      expect(lock.method, LockMethod.password);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      expect(tester.widget<ListTile>(method()).enabled, isTrue);
      Future<void> switchMode() async {
        await tap('Unlock method');
        await tap('2048 disguise');
        await tester.enterText(fields.first, password);
        await tap('Next');
      }

      await switchMode();
      await tap('Cancel');
      expect(lock.method, LockMethod.password);
      await switchMode();
      for (final action in ['Next', 'Save']) {
        for (final cell in '1234'.split('')) {
          await tap(cell);
        }
        await tap(action);
      }
      expect(lock.method, LockMethod.pin);
      expect(await tester.runAsync(() => lock.change(current: '1234')), isTrue);
      await tester.pumpAndSettle();
      expectDisabled();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );
}
