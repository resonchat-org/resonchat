// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:matrix/matrix.dart' as mx;
import 'package:omemo_dart/omemo_dart.dart';
import 'package:omemo_pq/omemo_pq.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const config = XmppConfig('me@example.org', 'secret', null);
  const source = StoredAccount(id: 'source', config: config);
  const target = StoredAccount(id: 'target', config: config);
  const password = 'test中文🔑';
  final vectors = jsonDecode(
    File('test/migration/vectors.json').readAsStringSync(),
  ) as Json;
  AccountDatabase database() {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    return db;
  }

  // Synthetic CEB fixtures encrypted independently with Node crypto.
  for (final version in ['2', '3', '4', '5']) {
    test('CEB $version decrypts, joins media, and skips duplicates', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final temp = await Directory.systemTemp.createTemp();
      addTearDown(() => temp.delete(recursive: true));
      final cache = MediaStore(supportDirectory: () async => temp);
      final db = database();
      for (final attempt in [0, 1, if (version == '2') 2]) {
        if (attempt == 2) {
          final previous = await db.select(db.messages).getSingle();
          await cache.deletePath(
            (await db.downloadsDao.path(previous.downloadKey))!,
          );
        }
        final expected = attempt == 0 ? 1 : 0;
        final input = await MigrationInput.open(
          Stream.value(base64Decode(vectors[version])),
          version == '5' ? '03' * 32 : password,
          format: MigrationFormat.ceb,
        );
        final account = StoredAccount(
          id: 'target',
          config: XmppConfig(input.header['user'], '', null),
        );
        expect(await input.restore(db, account, media: cache), expected);
      }
      final msg = await db.select(db.messages).getSingle();
      expect(
        utf8.decode(
          (await cache.readBytes(
            (await db.downloadsDao.path(msg.downloadKey))!,
          ))!,
        ),
        'abc',
      );
      expect(Directory('${temp.path}/media').listSync(), hasLength(1));
      expect(msg.body, '你好');
    });
  }

  test(
    'single-tag imports reject unverified data before exposing rows',
    () async {
      final bad = base64Decode(vectors['3'])..last ^= 1;
      await expectLater(
        MigrationInput.open(
          Stream.value(bad),
          password,
          format: MigrationFormat.ceb,
        ),
        throwsA(anything),
      );
      await expectLater(
        StagedRows.megolm(
          Stream.value(base64Decode(vectors['cinny'])),
          'bad password',
        ),
        throwsFormatException,
      );
    },
  );
  // Empty arrays exported by Element and Cinny's locked Rust WASM package.
  for (final app in ['element', 'cinny']) {
    test('reads $app armor with unicode password', () async {
      final staged = await StagedRows.megolm(
        Stream.fromIterable(
          base64Decode(vectors[app]).map((n) => Uint8List.fromList([n])),
        ),
        password,
      );
      addTearDown(staged.close);
      expect(await staged.read().toList(), isEmpty);
    });
  }

  test('private devices are opt-in and re-sealed on the target', () async {
    await OmemoPq.init();
    FlutterSecureStorage.setMockInitialValues({});
    final db = database(), to = database();
    final classic = OmemoDeviceStore.database(source.id, db);
    final pq = Omemo2DeviceStore.database(source.id, db);
    await classic.save(
      await AxolotlDevice.generateNewDevice(source.userId, preKeyCount: 2),
    );
    await pq.save(
      Omemo2SealedState(await Omemo2DeviceState.generate(jid: source.userId)),
    );
    final plain = await openMigration(
      exportMigration(db, source, password),
      password,
    ).toList();
    expect(
      plain.whereType<Json>().any((e) => e.containsKey('devices')),
      isFalse,
    );
    expect(plain.whereType<Uint8List>(), isEmpty);
    final blocks = await exportMigration(
      db,
      source,
      password,
      identity: true,
    ).toList();
    final input = await MigrationInput.open(
      Stream.fromIterable(blocks),
      password,
    );
    await input.restore(to, target);
    expect(
      await OmemoDeviceStore.database(target.id, to).migrationSnapshot(),
      await classic.migrationSnapshot(),
    );
    expect(
      await Omemo2DeviceStore.database(target.id, to).migrationSnapshot(),
      await pq.migrationSnapshot(),
    );
    expect(
      await to.metadataDao.metaValue('omemo_device_blob'),
      isNot(await db.metadataDao.metaValue('omemo_device_blob')),
    );
    blocks.last.last ^= 1;
    await expectLater(
      openMigration(Stream.fromIterable(blocks), password).drain<void>(),
      throwsA(anything),
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('media only opt-in, duplicate import and mismatched account', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp();
    addTearDown(() => temp.delete(recursive: true));
    final cache = MediaStore(supportDirectory: () async => temp);
    final path = await cache.writeBytes(Uint8List.fromList([1, 2, 3]), 'a.jpg');
    final db = database(), to = database();
    await db.customStatement("INSERT INTO chats(jid) VALUES ('peer')");
    final rowId = await db.customInsert(
      "INSERT INTO messages(chat_jid,sender,body,incoming) VALUES ('peer','peer','body',1)",
    );
    await db.downloadsDao.put((chat: 'peer', event: rowId.toString()), path);
    await db.roomsDao.saveRoomMembers('peer', 'cached-member');
    await db.roomsDao.saveRoomDescription('peer', 'cached-description');
    await db.cacheDao.storeThumbnail(
      'peer',
      'cached-avatar',
      Uint8List.fromList([4, 5]),
    );
    await db.customStatement(
      "INSERT INTO roster_entries(jid) VALUES ('cached-contact')",
    );
    final blocks = await exportMigration(
      db,
      source,
      password,
      attachments: true,
      media: cache,
    ).toList();
    final records = await openMigration(
      Stream.fromIterable(blocks),
      password,
    ).toList();
    expect(jsonEncode(records), isNot(contains('cached-')));
    Future<MigrationInput> open() =>
        MigrationInput.open(Stream.fromIterable(blocks), password);
    final wrong = await open();
    expect(wrong.header['identity'], false);
    await expectLater(
      wrong.restore(
        to,
        const StoredAccount(
          id: 'other',
          config: XmppConfig('other@example.org', '', null),
        ),
      ),
      throwsFormatException,
    );
    await wrong.close();
    final truncated = await MigrationInput.open(
      Stream.fromIterable(blocks.take(blocks.length - 1)),
      password,
    );
    await expectLater(
      truncated.restore(to, target, media: cache),
      throwsFormatException,
    );
    expect(await to.select(to.messages).get(), isEmpty);
    expect(Directory('${temp.path}/media').listSync(), hasLength(1));
    await (await open()).restore(to, target, media: cache);
    await (await open()).restore(to, target, media: cache);
    final msg = await to.select(to.messages).getSingle();
    expect((await to.downloadsDao.path(msg.downloadKey))!, isNot(path));
    expect((await to.select(to.messageDownloads).getSingle()).size, 3);
    expect(
      await cache.readBytes((await to.downloadsDao.path(msg.downloadKey))!),
      [1, 2, 3],
    );
    await cache.deletePath((await to.downloadsDao.path(msg.downloadKey))!);
    await (await open()).restore(to, target, media: cache);
    final repaired = await to.select(to.messages).getSingle();
    expect(
      await cache.readBytes(
        (await to.downloadsDao.path(repaired.downloadKey))!,
      ),
      [1, 2, 3],
    );
  });

  test('Matrix attachment import repairs a stale path and preserves existing files', () async {
    FlutterSecureStorage.setMockInitialValues({});
    const account = StoredAccount(
      id: 'mx',
      config: MatrixConfig('@me:example.org'),
    );
    final temp = await Directory.systemTemp.createTemp();
    addTearDown(() => temp.delete(recursive: true));
    final cache = MediaStore(supportDirectory: () async => temp);
    final source = database(), target = database();
    const key = (chat: '!room:example.org', event: 'event');
    final original = await cache.writeBytes(
      Uint8List.fromList([7, 8, 9]),
      'file',
    );
    await source.downloadsDao.put(key, original);
    await target.downloadsDao.put(key, '${temp.path}/missing');
    final blocks = await exportMigration(
      source,
      account,
      password,
      attachments: true,
      media: cache,
    ).toList();
    Future<String> restore() async {
      final input = await MigrationInput.open(
        Stream.fromIterable(blocks),
        password,
      );
      await input.restore(target, account, media: cache);
      return (await target.downloadsDao.path(key))!;
    }

    final path = await restore();
    expect(await cache.readBytes(path), [7, 8, 9]);
    expect((await target.select(target.messageDownloads).getSingle()).size, 3);
    expect(await restore(), path);
  });

  test('multiple pages and a record spanning compressed blocks', () async {
    final db = database(), to = database();
    await db.customStatement("INSERT INTO chats(jid) VALUES ('peer')");
    await db.customStatement(
      "WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM ids WHERE n<257) INSERT INTO messages(chat_jid,sender,body,incoming) SELECT 'peer','peer',CAST(n AS TEXT),1 FROM ids",
    );
    final large = '汉' * 100000;
    await db.customStatement("UPDATE messages SET body=? WHERE body='129'", [
      large,
    ]);
    final migration = await MigrationInput.open(
      exportMigration(db, source, password),
      password,
    );
    await migration.restore(to, target);
    final rows = await to.select(to.messages).get();
    expect(rows, hasLength(257));
    expect(rows.map((m) => m.body), contains(large));
  });
  const library = 'build/linux/x64/release/bundle/lib/';

  test('FluffyChat dump restores identity and events, wrong server and malformed boxes roll back', () async {
    await vod.init(libraryPath: '${Directory(library).absolute.path}/');
    const account = StoredAccount(
      id: 'mx',
      config: MatrixConfig('@me:example.org'),
    );
    const server = 'https://example.org';
    final db = database();
    final store = DriftMatrixStore(db);
    final sdk = mx.MatrixSdkDatabase('mx', store);
    final pickle = vod.Account().toPickleEncrypted(
      account.userId.toPickleKey(),
    );
    await sdk.storeClient(
      homeserverUrl: server,
      token: 'old',
      userId: mx.UserId(account.userId),
      deviceId: const mx.DeviceId('OLD'),
      olmAccount: pickle,
    );
    await store.openBox<Map>('box_events').put('e', {'body': 'hi'});
    const local = ['box_user_profiles', 'box_room_members', 'box_presences'];
    for (final box in local) {
      await store.openBox<Map>(box).put('local-only', {'data': box});
    }
    await store.openBox<String>('box_client').put('prev_batch', 'sync-token');
    await sdk.cacheCustomObject('local', {'note': 'local-only'});
    final normal = await openMigration(
      exportMigration(db, account, password),
      password,
    ).toList();
    expect(jsonEncode(normal), isNot(contains('box_client')));
    expect(jsonEncode(normal), isNot(contains('local-only')));
    final full = await exportMigration(
      db,
      account,
      password,
      identity: true,
    ).toList();
    final migration = await MigrationInput.open(
      Stream.fromIterable(full),
      password,
    );
    expect(migration.header['box_client'], isNot(contains('prev_batch')));
    expect(
      migration.header['box_client'],
      isNot(contains('custom_cache_local')),
    );
    await migration.restore(db, account);
    await expectLater(migration.restore(db, account), throwsStateError);
    for (final box in local) {
      expect(await store.openBox<Map>(box).get('local-only'), isNull);
    }
    expect(await store.openBox<Map>('box_events').get('e'), {'body': 'hi'});
    final dump = await sdk.exportDump();
    Future<int> restore(String text) async {
      final source = Stream.fromIterable(
        utf8.encode(text).map((b) => Uint8List.fromList([b])),
      );
      final input = await MigrationInput.open(
        source,
        '',
        format: MigrationFormat.fluffy,
      );
      return input.restore(db, account);
    }

    final client = store.openBox<String>('box_client');
    await client.put('homeserver_url', 'https://other.org');
    await expectLater(restore(dump), throwsFormatException);
    await client.put('homeserver_url', server);
    await client.put('token', 'new');
    final broken = jsonDecode(dump) as Json;
    broken.remove('box_rooms');
    await expectLater(restore(jsonEncode(broken)), throwsFormatException);
    expect(await client.get('token'), 'new');
    await restore(dump);
    expect(await client.get('token'), 'old');
    expect(await client.get('olm_account'), pickle);
    expect(await store.openBox<Map>('box_events').get('e'), {'body': 'hi'});
  }, skip: !File('${library}libvodozemac_bindings_dart.so').existsSync());
}
