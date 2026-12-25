// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/login/login_page.dart';
import 'package:resonchat/ui_features/login/login_viewmodel.dart';
import 'package:resonchat/ui_features/login/monocles_restore.dart';

class _RestoreHub extends AccountHub {
  _RestoreHub({this.db, this.accounts = const []}) : super(protocols: const []);

  final AppDatabase? db;
  @override
  final List<StoredAccount> accounts;
  int restores = 0;

  @override
  Future<T> migrateOffline<T>(
    StoredAccount account,
    Future<T> Function(AppDatabase) action, {
    bool Function(T)? leaveDisabled,
  }) async {
    restores++;
    final database = db;
    if (database != null) return action(database);
    return 1 as T;
  }
}

class _FakeLoginViewModel extends LoginViewModel {
  @override
  Future<LoginResult> connect({
    ProtocolId protocol = ProtocolId.xmpp,
    required String jid,
    required String password,
    String? host,
  }) async => const LoginResult.ok();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const password = 'test中文🔑';
  final vectors = jsonDecode(
    File('test/migration/vectors.json').readAsStringSync(),
  ) as Json;
  Stream<Uint8List> backup() =>
      Stream.value(base64Decode(vectors['3'] as String));

  test(
    'stages a monocles backup and restores it into the matching account',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final pending = await stageMonoclesBackup(backup(), password);
      addTearDown(pending.close);
      expect(pending.jid, contains('@'));

      final temp = await Directory.systemTemp.createTemp();
      addTearDown(() => temp.delete(recursive: true));
      final cache = MediaStore(supportDirectory: () async => temp);
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final account = StoredAccount(
        id: 'a',
        config: XmppConfig(pending.jid, '', null),
      );
      final hub = _RestoreHub(db: db, accounts: [account]);

      expect(await pending.restore(hub, account, media: cache), 1);
      expect(hub.restores, 1);
      expect((await db.select(db.messages).getSingle()).body, '你好');
    },
  );

  test('rejects a wrong backup password and a mismatched account', () async {
    await expectLater(
      stageMonoclesBackup(backup(), 'wrong password'),
      throwsA(anything),
    );

    final pending = await stageMonoclesBackup(backup(), password);
    addTearDown(pending.close);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final other = StoredAccount(
      id: 'other',
      config: const XmppConfig('other@example.org', '', null),
    );
    final hub = _RestoreHub(db: db, accounts: [other]);
    await expectLater(pending.restore(hub, other), throwsFormatException);
    expect(hub.restores, 0);
    expect(await db.select(db.messages).get(), isEmpty);
  });

  testWidgets('login prefills a pending backup and restores it after sign-in', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({});
    final pending = (await tester.runAsync(
      () => stageMonoclesBackup(backup(), password),
    ))!;
    addTearDown(() => tester.runAsync(pending.close));
    final account = StoredAccount(
      id: 'a',
      config: XmppConfig(pending.jid, '', null),
    );
    final hub = _RestoreHub(accounts: [account]);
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

    final fields = find.byType(TextField);
    expect(
      tester.widget<TextField>(fields.first).controller?.text,
      pending.jid,
    );
    expect(
      find.text('Sign in to ${pending.jid} to restore this backup'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('restore-monocles-backup')),
      findsOneWidget,
    );

    await tester.enterText(fields.first, 'other@example.org');
    await tester.enterText(fields.at(1), 'account-password');
    await tester.pump();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(
      find.text(
        'Sign in to ${pending.jid} to restore this backup, or remove the backup.',
      ),
      findsOneWidget,
    );

    await tester.enterText(fields.first, pending.jid);
    await tester.pump();
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byType(FilledButton));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(hub.restores, 1);
    expect(find.text('chats'), findsOneWidget);
  });

  testWidgets('login can remove a pending backup', (tester) async {
    final pending = (await tester.runAsync(
      () => stageMonoclesBackup(backup(), password),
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
      find.byKey(const ValueKey('pending-monocles-restore')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('pending-monocles-restore')),
      findsNothing,
    );
  });
}
