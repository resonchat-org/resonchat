// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Database-at-rest protection.
//
// The acceptance criterion is concrete: a rooted device that copies the
// database file away must not be able to read message bodies with `strings`
// or a hex dump. These tests check exactly that.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/connection/database_connection_io.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/security/vault.dart';

/// Unlocks the database the way `openAccountDatabase` does.
///
/// Delegates to the production probe rather than re-implementing it: that probe
/// is what is under test, and a copy here could drift away from it.
void applyKey(Database db, List<int> passphrase) =>
    applyCipherKey(db, passphrase);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('resonchat_db'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  bool hasCipher() {
    // SQLCipher exposes its version through cipher_version.
    final probe = sqlite3.openInMemory();
    try {
      final result = probe.select('PRAGMA cipher_version;');
      return result.isNotEmpty && result.first.values.first != null;
    } finally {
      probe.close();
    }
  }

  test(
    'native Drift reopens preferences and account data across PIN changes',
    () async {
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => dir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final opened = await Future.wait([
        openGlobalDatabase(),
        openGlobalDatabase(),
      ]);
      final prefs = opened.first;
      expect(opened.last, same(prefs));
      await prefs.preferencesDao.setString('locale', 'test-locale');
      const user = StoredAccount(
        id: 'account',
        config: XmppConfig('alice@example.org', 'test-secret-passphrase', null),
      );
      await globalDatabase.accountsDao.upsert(user);
      expect(
        await const FlutterSecureStorage().read(key: 'resonchat.accounts'),
        isNull,
      );
      final db = await openAccountDatabase(accountId: 'account');
      await expectLater(
        openAccountDatabase(accountId: 'account'),
        throwsStateError,
      );
      await expectLater(
        openAccountDatabase(accountId: '../other'),
        throwsArgumentError,
      );
      await db.metadataDao.setMetaValue('token', 'test-session');
      final vault = Vault.instance;
      await vault.change(next: 'abcd');
      FlutterSecureStorage.setMockInitialValues({});
      await vault.lock();
      await expectLater(db.metadataDao.metaValue('token'), throwsStateError);
      await expectLater(
        prefs.preferencesDao.getString('locale'),
        throwsStateError,
      );
      await closeGlobalDatabase();
      await expectLater(openGlobalDatabase(), throwsStateError);
      await expectLater(
        openAccountDatabase(accountId: 'account'),
        throwsStateError,
      );
      expect(await vault.unlock('abcd'), isTrue);
      await expectLater(db.metadataDao.metaValue('token'), throwsStateError);
      await db.close();
      await vault.change(current: 'abcd', next: '1234');
      await vault.lock();
      expect(await vault.unlock('1234'), isTrue);
      final reopened = await openAccountDatabase(accountId: 'account');
      expect(await reopened.metadataDao.metaValue('token'), 'test-session');
      await reopened.close();
      expect(
        await (await openGlobalDatabase()).preferencesDao.getString('locale'),
        'test-locale',
      );
      expect(
        (await globalDatabase.accountsDao.loadAll()).single.toJson(),
        user.toJson(),
      );
      await closeGlobalDatabase();
      final raw = latin1.decode(
        await File('${dir.path}/resonchat.sqlite3').readAsBytes(),
      );
      expect(raw, isNot(contains('test-secret-passphrase')));
      expect(raw, isNot(contains('alice@example.org')));
      await vault.change(current: '1234');
    },
  );

  test('the bundled SQLite is SQLCipher', () {
    expect(
      hasCipher(),
      isTrue,
      reason: 'pubspec.yaml must select the sqlcipher source for sqlite3',
    );
  });

  test('a keyed database hides message bodies in the raw file', () async {
    final file = File('${dir.path}/secret.sqlite3');
    final key = List<int>.generate(32, (i) => i + 1);

    final db = AccountDatabase(
      NativeDatabase.createInBackground(
        file,
        setup: (raw) {
          applyKey(raw, key);
        },
      ),
    );
    await db.conversationsDao.upsertChat('bob@example.org', title: 'Bob');
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('bob@example.org'),
        body: const Value('plaintext-canary-9f3a2b'),
        incoming: const Value(true),
      ),
    );
    await db.close();

    // The acceptance test: the canary must not appear anywhere in the file.
    final bytes = file.readAsBytesSync();
    expect(
      _containsSublist(bytes, utf8.encode('plaintext-canary-9f3a2b')),
      isFalse,
      reason: 'message body found in the database file — it is not encrypted',
    );

    // And the schema name must not leak either.
    expect(_containsSublist(bytes, utf8.encode('messages')), isFalse);

    // Opening without the key must fail rather than silently succeed.
    expect(() {
      final raw = sqlite3.open(file.path);
      try {
        raw.select('SELECT * FROM messages;');
      } finally {
        raw.close();
      }
    }, throwsA(anything));

    // With the key it works.
    final reopened = AccountDatabase(
      NativeDatabase.createInBackground(
        file,
        setup: (raw) {
          applyKey(raw, key);
        },
      ),
    );
    final rows = await reopened.messagesDao
        .watchMessages('bob@example.org')
        .first;
    expect(rows.single.body, 'plaintext-canary-9f3a2b');
    await reopened.close();
  });

  test('a wrong passphrase cannot read the database', () async {
    final file = File('${dir.path}/wrong.sqlite3');
    final key = List<int>.generate(32, (i) => i);

    final db = AccountDatabase(
      NativeDatabase.createInBackground(
        file,
        setup: (raw) {
          applyKey(raw, key);
        },
      ),
    );
    await db.conversationsDao.upsertChat('carol@example.org');
    await db.close();

    expect(() {
      final raw = sqlite3.open(file.path);
      try {
        final wrong = List<int>.filled(32, 9);
        applyKey(raw, wrong);
      } finally {
        raw.close();
      }
    }, throwsA(anything));
  });

  test('an unkeyed database does leak, proving the test can fail', () async {
    // Guards against a false pass: if the canary check were vacuous, this
    // would still pass and the previous test would prove nothing.
    final file = File('${dir.path}/plain.sqlite3');
    final db = AccountDatabase(NativeDatabase.createInBackground(file));
    await db.conversationsDao.upsertChat('dave@example.org');
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('dave@example.org'),
        sender: const Value('dave@example.org'),
        body: const Value('plaintext-canary-9f3a2b'),
        incoming: const Value(true),
      ),
    );
    await db.close();

    final bytes = file.readAsBytesSync();
    expect(
      _containsSublist(bytes, utf8.encode('plaintext-canary-9f3a2b')),
      isTrue,
    );
  });

  test('the key probe refuses a file that is not encrypted', () async {
    // The bug this pins down: the open path used to catch *any* probe failure
    // and fall back to opening the file unkeyed. A file that is not encrypted
    // would then keep working, silently, while the app went on telling the user
    // that message history is encrypted at rest.
    // Refusing is the only honest outcome — the alternative is a database that
    // quietly is not the one we claim.
    final file = File('${dir.path}/downgrade.sqlite3');
    final plain = AccountDatabase(NativeDatabase.createInBackground(file));
    await plain.conversationsDao.upsertChat('erin@example.org');
    await plain.close();

    final raw = sqlite3.open(file.path);
    try {
      expect(
        () => applyKey(raw, List<int>.filled(32, 3)),
        throwsA(anything),
        reason: 'a plaintext file must not open as if it were keyed',
      );
    } finally {
      raw.close();
    }
  });
}

bool _containsSublist(List<int> haystack, List<int> needle) {
  if (needle.isEmpty || needle.length > haystack.length) return false;
  outer:
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}
