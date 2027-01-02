// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/persistence/account/storage_usage.dart';
import 'package:resonchat/persistence/media_store.dart';

void main() {
  late AccountDatabase db;
  late Directory root;
  late MediaStore media;
  setUp(() async {
    db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/media').create();
    media = MediaStore(supportDirectory: () async => root);
  });

  test('thumbnail cleanup preserves avatars, downloads and duration', () async {
    const key = (chat: 'room', event: 'media');
    await db.downloadsDao.put(key, 'p', facts: (size: 300, durationMs: 4000));
    await db.customStatement(
      "INSERT INTO media_thumbnails VALUES('p',zeroblob(20),0)",
    );
    await db.customStatement(
      "INSERT INTO avatar_cache VALUES('key','revision',zeroblob(10))",
    );
    await clearStorage(
      db,
      ProtocolId.matrix,
      media,
      {},
      clearCache: [CacheGroup.thumbnails],
    );
    expect(await CacheGroup.thumbnails.usage(db), 0);
    expect(await CacheGroup.avatars.usage(db), 10);
    expect((await db.select(db.messageDownloads).getSingle()).durationMs, 4000);
  });

  Future<String> file(String name) async =>
      (await File('${root.path}/media/rc2_$name').writeAsBytes([1, 2, 3])).path;
  Future<int> add(
    String path, {
    String chat = 'a',
    int status = MessageSendStatus.send,
  }) async {
    await db.conversationsDao.upsertChat(chat);
    return db.messagesDao.insertMessageRow(
      MessagesCompanion.insert(
        chatJid: chat,
        sender: 'me',
        body: 'photo',
        incoming: false,
        mediaMime: const Value('image/gif'),
        sendStatus: Value(status),
      ),
      localPath: path,
    );
  }

  Future<AccountStorage> scan([ProtocolId protocol = ProtocolId.xmpp]) async =>
      inspectStorage(db, protocol, media, await cacheUsage(db));

  test(
    'index changes update the timeline without rewriting messages',
    () async {
      final path = await file('image');
      final id = await add('');
      final timeline = db.messagesDao.watchTimeline('a');
      expect((await timeline.first).single.path, isEmpty);
      final added = timeline.firstWhere((rows) => rows.single.path == path);
      await db.downloadsDao.put((chat: 'a', event: id.toString()), path);
      await added;
      final data = await scan();
      expect(data.files[path]?.kind, FileKind.images);
      expect(data.files[path]?.bytes, 3);
      final removed = timeline.firstWhere((rows) => rows.single.path.isEmpty);
      expect(
        await clearStorage(db, ProtocolId.xmpp, media, data.files),
        isTrue,
      );
      expect((await removed).single.message.body, 'photo');
      expect(File(path).existsSync(), isFalse);
      expect(await db.select(db.messageDownloads).get(), isEmpty);
    },
  );

  test('shared copies count once and a stale selection cannot remove new references', () async {
    final path = await file('shared');
    await add(path);
    final before = await scan();
    await add(path, chat: 'b');
    final current = await scan();
    expect(current.files, hasLength(1));
    expect(current.inChat('a'), isEmpty);
    expect(
      await clearStorage(db, ProtocolId.xmpp, media, before.files),
      isFalse,
    );
    expect(File(path).existsSync(), isTrue);
    expect((await db.messagesDao.clearChatMessages('a')).paths, isEmpty);
    expect((await scan()).inChat('b'), hasLength(1));
    expect((await db.messagesDao.clearChatMessages('b')).paths, [path]);
    expect(await db.select(db.messageDownloads).get(), isEmpty);
  });

  test(
    'cache eviction preserves exported files, uploads, retries and messages',
    () async {
      final outside = await File('${root.path}/rc2_saved')
          .writeAsString('saved');
      await add(outside.path);
      for (final status in [
        MessageSendStatus.waiting,
        MessageSendStatus.unsend,
        MessageSendStatus.sendFailed,
      ]) {
        await add(await file('$status'), status: status);
      }
      await db.roomsDao.saveRoomDescription('a', 'description');
      final data = await scan();
      expect(data.files, isEmpty);
      expect(data.cacheBytes, greaterThan(0));
      await clearStorage(
        db,
        ProtocolId.xmpp,
        media,
        {},
        clearCache: CacheGroup.values,
      );
      expect((await scan()).cacheBytes, 0);
      expect(outside.existsSync(), isTrue);
      expect(await db.select(db.messageDownloads).get(), hasLength(4));
      expect(await db.select(db.messages).get(), hasLength(4));
    },
  );

  test('Matrix removes only selected downloads and keeps events', () async {
    const room = '!a:test';
    final store = DriftMatrixStore(db, media: media);
    final box = store.openBox<Map>('box_events');
    final key = mx.TupleKey(room, 'one').toString();
    await box.put(key, {
      'content': {'msgtype': 'm.audio'},
    });
    final first = await file('first'), second = await file('other.pdf');
    await store.attachDownload(room, 'one', first, store.historyRevision);
    await store.attachDownload(room, 'two', second, store.historyRevision);
    final data = await scan(ProtocolId.matrix);
    expect(data.files[first]?.kind, FileKind.audio);
    expect(data.files[second]?.kind, FileKind.documents);
    final removed = <String>{};
    db.onMediaRemoved = removed.addAll;
    await clearStorage(db, ProtocolId.matrix, media, {
      first: data.files[first]!,
    });
    expect(removed, {first});
    expect(await db.downloadsDao.paths(room), {'two': second});
    expect(await box.get(key), isNotNull);
    expect(File(first).existsSync(), isFalse);
    expect(File(second).existsSync(), isTrue);
  });
}
