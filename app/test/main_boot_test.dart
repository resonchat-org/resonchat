// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Startup used to run straight through `main()` before `runApp`. Anything that
// threw on the way — an unreadable keystore, a database that refused to open
// unencrypted, storage that is simply not there — produced a process with no
// window and no message: the reason existed only in logcat. These tests hold the
// replacement: the failure reaches a person, and it can be retried.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/main.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/security/vault.dart';
import 'package:resonchat/ui_features/disguise/disguise_2048_page.dart';

/// A boot that fails, standing in for the platform-touching real one — which
/// cannot run here at all (its first step, `getApplicationSupportDirectory`,
/// never completes without a real platform behind it).
Future<StartupResult> _failingBoot() async {
  throw StateError(
    'The database key is unavailable, so /data/.../resonchat.sqlite3 cannot be '
    'opened. Not falling back to an unencrypted database.',
  );
}

void main() {
  test('fresh installs start with onboarding instead of the login form', () {
    expect(
      initialAppRoute(hasAccounts: false, hasEnabledAccounts: false),
      '/welcome',
    );
    expect(
      initialAppRoute(hasAccounts: true, hasEnabledAccounts: true),
      '/chats',
    );
    expect(
      initialAppRoute(hasAccounts: true, hasEnabledAccounts: false),
      '/accounts',
    );
  });

  testWidgets(
    'normal lock rejects the wrong password and boots once on Enter',
    (tester) async {
      const password = '这是一段测试用的中文长密码🌙🍀星';
      final lock = AppLock.instance;
      expect(
        await lock.change(method: LockMethod.password, next: password),
        isTrue,
      );
      await Vault.instance.lock();
      var starts = 0;
      await tester.pumpWidget(
        StartupGate(
          boot: () {
            starts++;
            return _failingBoot();
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Disguise2048Page), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isTrue,
      );
      await tester.enterText(find.byType(TextField), 'wrong');
      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();
      expect(starts, 0);
      expect(find.text('Incorrect password'), findsOneWidget);
      await tester.enterText(find.byType(TextField), password);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(starts, 1);
      expect(await lock.change(current: password), isTrue);
    },
  );

  testWidgets('cold lock gates all boot work until a valid PIN', (
    tester,
  ) async {
    await Vault.instance.change(next: 'abcd');
    await Vault.instance.lock();
    var starts = 0;
    await tester.pumpWidget(
      StartupGate(
        boot: () {
          starts++;
          return _failingBoot();
        },
      ),
    );
    await tester.pumpAndSettle();
    final game = tester.widget<Disguise2048Page>(find.byType(Disguise2048Page));
    expect(starts, 0);
    expect(await AppLock.instance.tryUnlock('0000'), isFalse);
    expect(starts, 0);
    expect(await AppLock.instance.tryUnlock('abcd'), isTrue);
    game.onUnlocked();
    await tester.pumpAndSettle();
    expect(starts, 1);
    await AppLock.instance.change(current: 'abcd');
  });

  testWidgets('a startup failure is explained on screen, not swallowed', (
    tester,
  ) async {
    await tester.pumpWidget(const StartupGate(boot: _failingBoot));
    await tester.pumpAndSettle();

    expect(find.text('ResonChat could not start'), findsOneWidget);
    expect(
      find.textContaining('will not fall back to storing it unencrypted'),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
  });

  testWidgets('the failure screen carries the underlying reason', (
    tester,
  ) async {
    // A bug report needs the actual exception, not a paraphrase of it.
    await tester.pumpWidget(const StartupGate(boot: _failingBoot));
    await tester.pumpAndSettle();

    expect(find.text('Technical details'), findsOneWidget);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('Not falling back to an unencrypted database'),
    );
  });

  testWidgets('retrying runs the boot again', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(
      StartupGate(
        boot: () {
          attempts++;
          return _failingBoot();
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(attempts, 1);

    await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
    await tester.pumpAndSettle();
    expect(attempts, 2, reason: 'the button must actually retry');
    // Still on the failure screen, since this boot failed too. The point is
    // that an attempt happened without a relaunch.
    expect(find.text('ResonChat could not start'), findsOneWidget);
  });

  testWidgets('booting shows progress rather than a blank window', (
    tester,
  ) async {
    // A boot that never finishes is not an error, and must not look like one.
    final gate = StartupGate(boot: () => Completer<StartupResult>().future);
    await tester.pumpWidget(gate);
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });
}
