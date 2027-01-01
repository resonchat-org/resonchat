// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/login/auth_layout.dart';
import 'package:resonchat/ui_features/login/login_page.dart';
import 'package:resonchat/ui_features/login/login_viewmodel.dart';
import 'package:resonchat/ui_features/login/register_page.dart';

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
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed !=
        null;
    await show('zh');
    expect(find.byType(AuthBrandMark), findsOneWidget);
    expect(find.byType(ExpressiveCard), findsOneWidget);
    expect(find.text('欢迎回来'), findsOneWidget);
    expect(find.text('使用 XMPP 或 Matrix 账号登录'), findsOneWidget);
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
    expect(find.byType(AuthBrandMark), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Sign in with XMPP or Matrix'), findsOneWidget);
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
        await tester.ensureVisible(find.text('Create account'));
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
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );
        await tester.enterText(fields.at(3), 'secret');
        await tester.pumpAndSettle();
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNotNull,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'desktop auth dialogs share the login size and omit the inner card',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      late DesktopWindowsState windows;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppThemeTokens.light(),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: DesktopWindows(
              child: Builder(
                builder: (context) {
                  windows = DesktopWindows.maybeOf(context)!;
                  return const Scaffold(body: SizedBox.expand());
                },
              ),
            ),
          ),
        ),
      );
      expect(DesktopTask.register.size, DesktopTask.addAccount.size);

      unawaited(
        windows.showTask(
          DesktopTask.addAccount,
          (_) => const LoginPage(addAccountMode: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
      expect(find.byType(ExpressiveCard), findsNothing);
      expect(tester.getSize(find.byType(Dialog)), DesktopTask.addAccount.size);
      expect(
        tester.getSize(find.byType(LoginPage)).width,
        DesktopTask.addAccount.size.width,
      );
      expect(
        tester
            .widget<Scaffold>(
              find.descendant(
                of: find.byType(LoginPage),
                matching: find.byType(Scaffold),
              ),
            )
            .backgroundColor,
        Theme.of(tester.element(find.byType(LoginPage)))
            .colorScheme
            .surfaceBright,
      );

      final scroll = find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      expect(tester.state<ScrollableState>(scroll).position.maxScrollExtent, 0);
      final mark = tester.getSize(find.byType(AuthBrandMark));
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(AuthBrandMark)), mark);
      final restore = find.byKey(const ValueKey('restore-from-backup'));
      await tester.ensureVisible(restore);
      await tester.pumpAndSettle();
      expect(restore.hitTestable(), findsOneWidget);
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(find.byType(RegisterPage), findsOneWidget);
      expect(find.byType(ExpressiveCard), findsNothing);
      expect(find.byType(Dialog), findsNWidgets(2));
      expect(
        tester.getSize(find.byType(Dialog).last),
        DesktopTask.addAccount.size,
      );
      expect(
        tester.getSize(find.byType(RegisterPage)).width,
        DesktopTask.addAccount.size.width,
      );
      expect(
        tester
            .widget<Scaffold>(
              find.descendant(
                of: find.byType(RegisterPage),
                matching: find.byType(Scaffold),
              ),
            )
            .backgroundColor,
        Theme.of(tester.element(find.byType(RegisterPage)))
            .colorScheme
            .surfaceBright,
      );
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('a login opened from onboarding can return to welcome', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const LoginPage()),
              ),
              child: const Text('open login'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open login'));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('open login'), findsOneWidget);
  });

  group('XMPP default encryption', () {
    late _LoginHub hub;
    late GlobalDatabase prefs;
    late ProviderContainer container;

    setUp(() {
      hub = _LoginHub();
      prefs = GlobalDatabase(NativeDatabase.memory());
      addTearDown(prefs.close);
      container = ProviderContainer.test(
        overrides: [
          accountHubProvider.overrideWithValue(hub),
          globalDatabaseProvider.overrideWithValue(prefs),
        ],
      );
    });

    Future<LoginResult> signIn(String jid) => container
        .read(loginViewModelProvider.notifier)
        .connect(jid: jid, password: 'secret');

    test(
      'only the first successful XMPP login prompts, even if disabled later',
      () async {
        hub.fail = true;
        final failed = await signIn('alice@example.org');
        expect(failed.success, isFalse);
        expect(failed.chooseXmppEncryption, isFalse);
        hub.fail = false;
        expect(
          (await signIn('alice@example.org')).chooseXmppEncryption,
          isTrue,
        );
        hub.accounts[0] = hub.accounts.single.copyWith(enabled: false);
        expect((await signIn('bob@example.org')).chooseXmppEncryption, isFalse);
        expect(await prefs.preferencesDao.storedGlobalTrack(), isNull);
      },
    );

    for (final choice in [Track.omemo, Track.pqOmemo]) {
      final desktop = choice == Track.omemo;
      testWidgets(
        'choosing ${choice.name} saves the default and survives account removal',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = desktop
              ? const Size(1200, 800)
              : const Size(360, 640);
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );

          if (desktop) {
            final matrix = await container
                .read(loginViewModelProvider.notifier)
                .connect(
                  protocol: ProtocolId.matrix,
                  jid: '@alice:example.org',
                  password: 'secret',
                );
            expect(matrix.success, isTrue);
            expect(matrix.chooseXmppEncryption, isFalse);
          }
          expect(await container.read(globalTrackProvider.future), Track.omemo);
          const chats = Scaffold(body: Text('chats'));
          final login = LoginPage(
            addAccountMode: desktop,
            autoConnect: !desktop,
            initialUserId: 'alice@example.org',
            initialPassword: 'secret',
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                theme: desktop ? AppThemeTokens.light() : AppThemeTokens.dark(),
                locale: Locale(desktop ? 'en' : 'zh'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                initialRoute: desktop ? '/add' : '/',
                routes: {'/chats': (_) => chats, '/add': (_) => login},
                home: desktop ? chats : login,
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (desktop) {
            await tester.tap(find.byType(FilledButton));
            await tester.pumpAndSettle();
          }
          final dialog = find.byType(AdaptiveDialog);
          final l = tester.element(dialog).l10n;
          expect(find.text(l.chooseDefaultEncryption), findsOneWidget);
          expect(find.textContaining('CISA'), findsOneWidget);
          expect(find.textContaining('Anthropic'), findsOneWidget);
          expect(find.text(l.xmppPqExperimentalBody), findsOneWidget);
          expect(tester.widget<AdaptiveDialog>(dialog).actions, [
            isA<TextButton>(),
            isA<FilledButton>(),
          ]);
          expect(await prefs.preferencesDao.storedGlobalTrack(), isNull);
          final button = find.text(
            choice == Track.pqOmemo ? l.useRecommendedPq : l.keepStandardOmemo,
          );
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(find.text('chats'), findsOneWidget);
          expect(await prefs.preferencesDao.storedGlobalTrack(), choice);
          expect(await container.read(globalTrackProvider.future), choice);

          hub.accounts.clear();
          expect(
            (await signIn('bob@example.org')).chooseXmppEncryption,
            isFalse,
          );
        },
        variant: TargetPlatformVariant.only(
          desktop ? TargetPlatform.linux : TargetPlatform.android,
        ),
      );
    }
  });

  testWidgets('registration handoff prefills credentials and opens chats', (
    tester,
  ) async {
    final fake = _FakeLoginViewModel();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [loginViewModelProvider.overrideWith(() => fake)],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routes: {'/chats': (_) => const Scaffold(body: Text('chats'))},
          home: const LoginPage(
            initialProtocol: ProtocolId.matrix,
            initialUserId: '@alice:example.org',
            initialPassword: 'secret',
            initialHost: 'https://matrix.example.org',
            autoConnect: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(fake.calls, 1);
    expect(fake.protocol, ProtocolId.matrix);
    expect(fake.jid, '@alice:example.org');
    expect(fake.password, 'secret');
    expect(fake.host, 'https://matrix.example.org');
    expect(find.text('chats'), findsOneWidget);
  });
}

class _LoginHub extends Fake implements AccountHub {
  @override
  final accounts = <StoredAccount>[];
  bool fail = false;

  @override
  Future<bool> addAndConnect(
    AccountConfig config, {
    Future<void> Function(AccountDatabase db, StoredAccount account)?
    beforeConnect,
  }) async {
    if (fail) throw StateError('Offline');
    accounts.add(StoredAccount(id: config.userId, config: config));
    return true;
  }
}

class _FakeLoginViewModel extends LoginViewModel {
  int calls = 0;
  ProtocolId? protocol;
  String? jid;
  String? password;
  String? host;

  @override
  Future<LoginResult> connect({
    ProtocolId protocol = ProtocolId.xmpp,
    required String jid,
    required String password,
    String? host,
    Future<void> Function(AccountDatabase db, StoredAccount account)?
    beforeConnect,
  }) async {
    calls++;
    this.protocol = protocol;
    this.jid = jid;
    this.password = password;
    this.host = host;
    return const LoginResult.ok();
  }
}
