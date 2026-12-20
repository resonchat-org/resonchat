// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/matrix/store.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';

void main() {
  test(
    'SDK timeline projects one event without writing to the XMPP message table',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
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
      expect(await db.watchMessages(id).first, isEmpty);
      expect(
        (await db.customSelect('SELECT * FROM matrix_events').get()),
        hasLength(1),
      );
    },
  );

  test(
    'Matrix rollback, ordered reads and client disposal preserve app storage',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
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
      await db.setMetaValue('keep', 'yes');
      await mx.Client('test', database: api).dispose();
      await api.clear();
      expect(await box.getAllKeys(), isEmpty);
      expect(await db.metaValue('keep'), 'yes');
    },
  );
}
