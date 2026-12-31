// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/migration/backup_restore.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';

class _RestoreHub extends AccountHub {
  _RestoreHub({required this.db, required this.accounts})
    : super(protocols: const []);

  final AccountDatabase db;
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
    return action(db);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const password = 'test中文🔑';
  final vectors = jsonDecode(
    File('test/migration/vectors.json').readAsStringSync(),
  ) as Json;
  Stream<Uint8List> ceb() => Stream.value(base64Decode(vectors['3'] as String));
  Stream<Uint8List> megolm() =>
      Stream.value(base64Decode(vectors['cinny'] as String));

  test('only formats with an account identity can restore from backup', () {
    expect(MigrationFormat.native.hasAccountIdentity, isTrue);
    expect(MigrationFormat.ceb.hasAccountIdentity, isTrue);
    expect(MigrationFormat.fluffy.hasAccountIdentity, isTrue);
    expect(MigrationFormat.megolm.hasAccountIdentity, isFalse);
  });

  test(
    'detects the full Megolm header across chunks and preserves the input',
    () async {
      final bytes = base64Decode(vectors['cinny'] as String);
      final reader = ByteReader(
        Stream.fromIterable([
          bytes.sublist(0, 10),
          bytes.sublist(10, 25),
          bytes.sublist(25),
        ]),
      );
      addTearDown(reader.cancel);
      final source = await readMigrationSource(reader);
      expect(source.format, MigrationFormat.megolm);
      expect(await source.bytes.expand((b) => b).toList(), bytes);
    },
  );

  test(
    'FluffyChat validates the Matrix ID and flags session replacement',
    () async {
      Future<PendingBackupRestore> open(String id) => stageBackupRestore(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'box_client': {'user_id': id},
            }),
          ),
        ),
        '',
        format: MigrationFormat.fluffy,
      );
      await expectLater(open('invalid'), throwsFormatException);
      final pending = await open('@alice:example.org');
      addTearDown(pending.close);
      expect(pending.replacesIdentity, isTrue);
      expect(pending.matches(ProtocolId.matrix, '@alice:example.org'), isTrue);
      await pending.close();
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const account = StoredAccount(
        id: 'mx',
        config: MatrixConfig('@alice:example.org'),
      );
      final hub = _RestoreHub(db: db, accounts: [account]);
      await expectLater(pending.restore(hub, account), throwsStateError);
      expect(hub.restores, 0);
    },
  );

  test('rejects Megolm key exports that cannot sign an account in', () async {
    await expectLater(
      stageBackupRestore(megolm(), password, format: MigrationFormat.megolm),
      throwsFormatException,
    );
  });

  test(
    'stages a Conversations backup and restores it into the matching account',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final pending = await stageBackupRestore(
        ceb(),
        password,
        format: MigrationFormat.ceb,
      );
      addTearDown(pending.close);
      expect(pending.protocol, ProtocolId.xmpp);
      expect(pending.userId, 'me@example.org');
      expect(pending.matches(ProtocolId.xmpp, 'Me@Example.org'), isTrue);
      expect(pending.matches(ProtocolId.matrix, pending.userId), isFalse);

      final temp = await Directory.systemTemp.createTemp();
      addTearDown(() => temp.delete(recursive: true));
      final cache = MediaStore(supportDirectory: () async => temp);
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final account = StoredAccount(
        id: 'a',
        config: XmppConfig(pending.userId, '', null),
      );
      final hub = _RestoreHub(db: db, accounts: [account]);

      expect(await pending.restore(hub, account, media: cache), 1);
      await expectLater(pending.restore(hub, account), throwsStateError);
      expect(hub.restores, 1);
      expect((await db.select(db.messages).getSingle()).body, '你好');
    },
  );

  test('rejects a wrong backup password and a mismatched account', () async {
    await expectLater(
      stageBackupRestore(ceb(), 'wrong password', format: MigrationFormat.ceb),
      throwsA(anything),
    );

    final pending = await stageBackupRestore(
      ceb(),
      password,
      format: MigrationFormat.ceb,
    );
    addTearDown(pending.close);
    final db = AccountDatabase(NativeDatabase.memory());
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

  test('stages a native Matrix backup for the matching account', () async {
    const account = StoredAccount(
      id: 'mx',
      config: MatrixConfig('@me:example.org'),
    );
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final blocks = await exportMigration(db, account, password).toList();
    final pending = await stageBackupRestore(
      Stream.fromIterable(blocks),
      password,
      format: MigrationFormat.native,
    );
    addTearDown(pending.close);
    expect(pending.protocol, ProtocolId.matrix);
    expect(pending.userId, account.userId);
    expect(pending.matches(ProtocolId.matrix, ' @me:example.org '), isTrue);
    expect(pending.matches(ProtocolId.xmpp, account.userId), isFalse);

    final to = AccountDatabase(NativeDatabase.memory());
    addTearDown(to.close);
    final hub = _RestoreHub(db: to, accounts: [account]);
    expect(await pending.restore(hub, account), 0);
    expect(hub.restores, 1);
  });
}
