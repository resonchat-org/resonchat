// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';

void main() {
  test('prepareSync consumes only a pending member eviction', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final store = DriftMatrixStore(db);
    final client = store.openBox<String>('box_client');
    await client.put('prev_batch', 'keep');
    await store.prepareSync();
    expect(await client.get('prev_batch'), 'keep');
    await db.metadataDao.setMetaValue('matrix_members_evicted', '1');
    await store.prepareSync();
    expect(await client.get('prev_batch'), isNull);
    expect(await db.metadataDao.metaValue('matrix_members_evicted'), isNull);
    await client.put('prev_batch', 'next');
    await store.prepareSync();
    expect(await client.get('prev_batch'), 'next');
  });

  test('only a full Matrix history wipe removes attachments', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final dir = await Directory('${root.path}/media').create();
    final file = await File('${dir.path}/1_photo').create();
    final other = await File('${dir.path}/2_photo').create();
    final store = DriftMatrixStore(
      db,
      media: MediaStore(supportDirectory: () async => root),
    );
    final api = mx.MatrixSdkDatabase('test', store);
    await db.downloadsDao.put((chat: '!room:test', event: 'event'), file.path);
    final revision = store.historyRevision;
    await api.clearCache();
    await mx.Client('test', database: api).dispose();
    expect(file.existsSync(), isTrue);
    await api.clear();
    expect(file.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
    final lateFile = await File('${dir.path}/3_late').create();
    expect(
      await store.attachDownload('!room:test', 'late', lateFile.path, revision),
      isNull,
    );
    expect(lateFile.existsSync(), isFalse);
  });

  test(
    'history uses replacement content from the original sender only',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final client = mx.Client(
        'history',
        database: mx.MatrixSdkDatabase('history', DriftMatrixStore(db)),
      );
      addTearDown(client.dispose);
      final room = mx.Room(id: const mx.RoomId('!room:test'), client: client);
      mx.Event event(int version, {String sender = '@alice:test'}) => mx.Event(
        content: {
          'msgtype': 'm.text',
          'body': version == 0 ? 'original' : 'fallback',
          if (version > 0) ...{
            'm.new_content': {'msgtype': 'm.text', 'body': 'edit $version'},
            'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$e0'},
          },
        },
        type: mx.EventTypes.Message,
        eventId: mx.EventId('\$e$version'),
        senderId: mx.UserId(sender),
        originServerTs: DateTime.utc(2026, 1, version + 1),
        room: room,
      );
      final original = event(0);
      final changes = [event(2), event(3, sender: '@bob:test'), event(1)];
      final versions = previousMatrixVersions(original, changes);
      expect(versions.map((e) => e.body), ['original', 'edit 1']);
      expect(original.applyEdits(changes).body, 'edit 2');
    },
  );

  test(
    'SDK timeline projects one event without writing to the XMPP message table',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final api = mx.MatrixSdkDatabase('test', DriftMatrixStore(db));
      final client = mx.Client('test', database: api);
      addTearDown(client.dispose);
      const id = mx.RoomId('!room:test');
      final room = mx.Room(id: id, client: client);
      final event = mx.Event(
        content: {'msgtype': 'm.text', 'body': 'hello'},
        type: mx.EventTypes.Message,
        eventId: const mx.EventId(r'$event'),
        senderId: const mx.UserId('@alice:test'),
        originServerTs: DateTime.utc(2026),
        room: room,
      );
      await api.storeEventUpdate(
        id,
        event,
        mx.EventUpdateType.timeline,
        client,
      );
      final stored = await api.getEventById(event.eventId, room);
      final row = matrixMessage(stored!, stored, '');
      expect(row.eventId, event.eventId);
      expect(row.body, 'hello');
      expect(row.security.plaintext, isTrue);
      expect(await db.messagesDao.watchMessages(id).first, isEmpty);
      expect(
        (await db.customSelect('SELECT * FROM matrix_events').get()),
        hasLength(1),
      );
    },
  );

  test(
    'Matrix rollback, ordered reads and client disposal preserve app storage',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = DriftMatrixStore(db);
      final box = store.openBox<Map>('box_events');
      await box.put('a', {'body': 'a'});
      await expectLater(
        store.transaction(() async {
          await box.delete('a');
          throw StateError('abort sync');
        }),
        throwsStateError,
      );
      expect(await box.getAll(['a', 'b', 'a']), [
        {'body': 'a'},
        null,
        {'body': 'a'},
      ]);
      final api = mx.MatrixSdkDatabase('test', store);
      await db.metadataDao.setMetaValue('keep', 'yes');
      await mx.Client('test', database: api).dispose();
      await api.clear();
      expect(await box.getAllKeys(), isEmpty);
      expect(await db.metadataDao.metaValue('keep'), 'yes');
    },
  );
}
