// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/config.dart';

/// Explicit large-file test. Needs ~1.6 GiB free in the temporary directory.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('round-trip one 513 MiB file through the encrypted disk cache and migration file', () async {
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('migration-test-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = MediaStore(supportDirectory: () async => dir);
    const size = 513 * 1024 * 1024;
    const password = 'migration-test-password';
    const account = StoredAccount(
      id: 'source',
      config: XmppConfig('a@example.org', '', null),
    );
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const chunkSize = 128 * 1024;
    Stream<Uint8List> source() async* {
      for (var offset = 0; offset < size; offset += chunkSize) {
        final block = Uint8List(chunkSize);
        ByteData.sublistView(block).setUint32(0, offset);
        yield block;
      }
    }

    final original = await cache.writeStream(source(), 'large.bin');
    await db.customStatement("INSERT INTO chats(jid) VALUES ('peer')");
    final id = await db.customInsert(
      "INSERT INTO messages(chat_jid,sender,body,incoming) VALUES ('peer','peer','large',1)",
    );
    await db.downloadsDao.put((chat: 'peer', event: id.toString()), original);
    final file = File('${dir.path}/large.resonbackup');
    await exportMigration(
      db,
      account,
      password,
      attachments: true,
      media: cache,
    ).cast<List<int>>().pipe(file.openWrite());
    expect(await file.length(), greaterThan(size));
    await db.customStatement('DELETE FROM messages');
    await cache.deletePath(original);
    final input = await MigrationInput.open(
      file.openRead().map(Uint8List.fromList),
      password,
    );
    await input.restore(db, account, media: cache);
    final row = await db.select(db.messages).getSingle();
    var offset = 0;
    await for (final block in cache.openRead(
      (await db.downloadsDao.path(row.downloadKey))!,
    )) {
      expect(ByteData.sublistView(block).getUint32(0), offset);
      offset += block.length;
    }
    expect(offset, size);
    stdout.writeln(
      'Transferred $offset bytes, peak RSS ${ProcessInfo.maxRss} bytes',
    );
  }, timeout: const Timeout(Duration(minutes: 30)));
}
