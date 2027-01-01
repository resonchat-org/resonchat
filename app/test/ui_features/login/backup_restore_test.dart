// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/migration/backup_restore.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/login/login_page.dart';
import 'package:resonchat/ui_features/login/login_viewmodel.dart';

class _RestoreHub extends AccountHub {
  _RestoreHub({this.accounts = const []}) : super(protocols: const []);

  @override
  final List<StoredAccount> accounts;
  int restores = 0;

  @override
  Future<T> migrateOffline<T>(
    StoredAccount account,
    Future<T> Function(AccountDatabase) action, {
    bool Function(T)? leaveDisabled,
  }) async {
    restores++;
    return 1 as T;
  }
}

class _FakeLoginViewModel extends LoginViewModel {
  static int prepared = 0;

  @override
  Future<LoginResult> connect({
    ProtocolId protocol = ProtocolId.xmpp,
    required String jid,
    required String password,
    String? host,
    Future<void> Function(AccountDatabase db, StoredAccount account)?
    beforeConnect,
  }) async {
    if (beforeConnect != null) prepared++;
    return const LoginResult.ok();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const password = 'test中文🔑';
  final vectors = jsonDecode(
    File('test/migration/vectors.json').readAsStringSync(),
  ) as Json;
  Stream<Uint8List> ceb() => Stream.value(base64Decode(vectors['3'] as String));

  Future<void> pumpLogin(
    WidgetTester tester, {
    required PendingBackupRestore pending,
    required _RestoreHub hub,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          loginViewModelProvider.overrideWith(_FakeLoginViewModel.new),
          accountHubProvider.overrideWithValue(hub),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routes: {'/chats': (_) => const Scaffold(body: Text('chats'))},
          home: LoginPage(pendingRestore: pending),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> signIn(WidgetTester tester, _RestoreHub hub) async {
    final hubBefore = hub.restores,
        preparedBefore = _FakeLoginViewModel.prepared;
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byType(FilledButton));
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (hub.restores == hubBefore &&
          _FakeLoginViewModel.prepared == preparedBefore &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
  }

  testWidgets(
    'login prefills a pending XMPP backup and restores it after sign-in',
    (tester) async {
      final pending = (await tester.runAsync(
        () => stageBackupRestore(ceb(), password, format: MigrationFormat.ceb),
      ))!;
      addTearDown(() => tester.runAsync(pending.close));
      final account = StoredAccount(
        id: 'a',
        config: XmppConfig(pending.userId, '', null),
      );
      final hub = _RestoreHub(accounts: [account]);
      await pumpLogin(tester, pending: pending, hub: hub);

      final fields = find.byType(TextField);
      expect(
        tester.widget<TextField>(fields.first).controller?.text,
        pending.userId,
      );
      expect(
        find.text('Sign in to ${pending.userId} to restore this backup'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('restore-from-backup')), findsOneWidget);
      expect(find.text('Restore from backup'), findsOneWidget);

      await tester.enterText(fields.first, 'other@example.org');
      await tester.enterText(fields.at(1), 'account-password');
      await tester.pump();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(
        find.text(
          'Sign in to ${pending.userId} to restore this backup, or remove the backup.',
        ),
        findsOneWidget,
      );

      await tester.enterText(fields.first, pending.userId);
      await tester.pump();
      await signIn(tester, hub);
      expect(_FakeLoginViewModel.prepared, greaterThan(0));
      expect(find.text('chats'), findsOneWidget);
    },
  );

  testWidgets(
    'login prefills a pending Matrix backup and restores it after sign-in',
    (tester) async {
      const matrix = StoredAccount(
        id: 'mx',
        config: MatrixConfig('@me:example.org'),
      );
      final pending = (await tester.runAsync(() async {
        final db = AccountDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final blocks = await exportMigration(db, matrix, password).toList();
        return stageBackupRestore(
          Stream.fromIterable(blocks),
          password,
          format: MigrationFormat.native,
        );
      }))!;
      addTearDown(() => tester.runAsync(pending.close));
      final hub = _RestoreHub(accounts: [matrix]);
      await pumpLogin(tester, pending: pending, hub: hub);

      expect(find.text('Matrix user ID'), findsOneWidget);
      final fields = find.byType(TextField);
      expect(
        tester.widget<TextField>(fields.first).controller?.text,
        matrix.userId,
      );
      expect(
        find.text('Sign in to ${matrix.userId} to restore this backup'),
        findsOneWidget,
      );

      await tester.enterText(fields.at(1), 'account-password');
      await tester.pump();
      await signIn(tester, hub);
      expect(hub.restores, 1);
      expect(find.text('chats'), findsOneWidget);
    },
  );

  testWidgets('login can remove a pending backup', (tester) async {
    final pending = (await tester.runAsync(
      () => stageBackupRestore(ceb(), password, format: MigrationFormat.ceb),
    ))!;
    addTearDown(() => tester.runAsync(pending.close));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LoginPage(pendingRestore: pending),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('pending-backup-restore')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pump();
    expect(find.byKey(const ValueKey('pending-backup-restore')), findsNothing);
  });
}
