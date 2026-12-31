// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';

const _id = mx.RoomId('!room:test');
const _token = 'local-1';

class _Store extends DriftMatrixStore {
  _Store(super.db);
  bool rollback = false;

  @override
  Future<void> transaction(Future<void> Function() action) =>
      super.transaction(() async {
        await action();
        if (rollback) throw StateError('abort before commit');
      });
}

class _Database extends MatrixDatabase {
  _Database(AccountDatabase db) : super('handoff', _Store(db));
  int commits = 0;
  String? draft;
  Future<T> handoff<T>(Future<T> Function() send) =>
      submit(_id, _token, send, draft: draft, onCommitted: () => commits++);
}

class _Client extends mx.Client {
  _Client(this.api) : super('handoff', database: api) {
    userID = const mx.UserId('@me:test');
    rooms.add(mx.Room(id: _id, client: this));
  }

  final _Database api;
  final response = Completer<mx.EventId>();
  final wire = Completer<int>();
  int? commitsAtUpload;

  @override
  Future<mx.MediaConfig> getConfig({
    Duration cacheLifetime = const Duration(days: 3),
    bool throwOnUpdateFailure = false,
  }) async => mx.MediaConfig();

  @override
  Future<Uri> uploadContent(
    Uint8List file, {
    String? filename,
    String? contentType,
  }) async {
    commitsAtUpload = api.commits;
    return Uri.parse('mxc://test/file');
  }

  @override
  Future<mx.EventId> sendMessage(
    mx.RoomId roomId,
    String eventType,
    String txnId,
    Map<String, Object?> body,
  ) {
    wire.complete(api.commits);
    return response.future;
  }
}

void main() {
  late File file;
  late AccountDatabase db;
  late _Client client;
  Future<void> close() async {
    await client.dispose();
    await db.close();
  }

  void open() {
    db = AccountDatabase(NativeDatabase(file));
    client = _Client(_Database(db));
  }

  Future<mx.Event?> echo() =>
      client.api.getEventById(const mx.EventId(_token), client.rooms.single);
  Future<String?> send() => client.api.handoff(
    () => client.rooms.single.sendTextEvent(
      'hello',
      txid: _token,
      parseCommands: false,
      parseMarkdown: false,
    ),
  );
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    file = File('${dir.path}/account.sqlite');
    open();
    addTearDown(close);
    await db.draftsDao.setDraft(_id, 'hello');
  });

  test(
    'commit consumes only the submitted draft before the server responds',
    () async {
      client.api.draft = 'hello';
      final result = send();
      expect(await client.wire.future, 1);
      expect(await db.draftsDao.draft(_id), isNull);
      expect((await echo())?.body, 'hello');
      client.response.complete(const mx.EventId(r'$sent'));
      expect(await result, r'$sent');
      expect(client.api.commits, 1);
      expect(await echo(), isNull);
    },
  );

  test(
    'server rejection leaves the failed echo and never restores the draft',
    () async {
      client.api.draft = 'hello';
      final result = send();
      expect(await client.wire.future, 1);
      client.response.completeError(
        mx.MatrixException.fromJson({'errcode': 'M_FORBIDDEN'}),
      );
      await expectLater(result, throwsA(isA<mx.MatrixException>()));
      expect((await echo())?.status, mx.EventStatus.error);
      expect(await db.draftsDao.draft(_id), isNull);
      expect(client.api.commits, 1);
    },
  );

  test(
    'another transaction in the same room cannot consume this submission',
    () async {
      client.api.draft = 'hello';
      await db.outboxDao.enqueue(outgoingJob(_id, _token, 'hello'));
      final result = client.api.handoff(
        () => client.rooms.single.sendTextEvent('hello', txid: 'other'),
      );
      expect(await client.wire.future, 0);
      client.response.complete(const mx.EventId(r'$other'));
      await result;
      expect(client.api.commits, 0);
      expect(await db.draftsDao.draft(_id), 'hello');
      expect((await db.outboxDao.pending(_id)).single.token, _token);
    },
  );

  test('a queued echo survives reopening without a replayable job', () async {
    await db.outboxDao.enqueue(outgoingJob(_id, _token, 'hello'));
    await db.outboxDao.enqueue(outgoingJob(_id, 'other', 'next'));
    final result = send();
    expect(await client.wire.future, 1);
    // Capture the committed file while the server response is still pending.
    final snapshot = File('${file.path}.snapshot');
    await db.customStatement('VACUUM INTO ?', [snapshot.path]);
    client.response.complete(const mx.EventId(r'$sent'));
    await result;
    await close();
    file = snapshot;
    open();
    await client.api.store.prepareSync();
    expect((await echo())?.status, mx.EventStatus.error);
    expect((await echo())?.body, 'hello');
    expect((await db.outboxDao.pending(_id)).map((j) => j.token), ['other']);
    expect(await db.draftsDao.draft(_id), 'hello');
  });

  test('rollback preserves the source and prevents a network send', () async {
    await db.outboxDao.enqueue(outgoingJob(_id, _token, 'hello'));
    client.api.draft = 'hello';
    (client.api.store as _Store).rollback = true;
    await expectLater(send(), throwsStateError);
    expect(client.wire.isCompleted, isFalse);
    expect(client.api.commits, 0);
    await close();
    open();
    expect(await echo(), isNull);
    expect(await db.draftsDao.draft(_id), 'hello');
    expect((await db.outboxDao.pending(_id)).single.token, _token);
  });

  test(
    'upload echoes commit once and retain retry bytes and a newer draft',
    () async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      await db.outboxDao.enqueue(
        outgoingJob(_id, _token, 'a.txt', hasFile: true),
        bytes: bytes,
      );
      client.api.draft = 'previous';
      final result = client.api.handoff(
        () => client.rooms.single.sendFileEvent(
          mx.MatrixFile(bytes: bytes, name: 'a.txt'),
          txid: _token,
        ),
      );
      expect(await client.wire.future, 1);
      expect(client.commitsAtUpload, 1);
      expect(await db.outboxDao.pending(_id), isEmpty);
      final uri = Uri(scheme: 'cache', host: 'file', path: _token);
      expect(await client.api.getFile(uri), bytes);
      final snapshot = File('${file.path}.upload');
      await db.customStatement('VACUUM INTO ?', [snapshot.path]);
      expect(await db.draftsDao.draft(_id), 'hello');
      client.response.complete(const mx.EventId(r'$sent'));
      await result;
      expect(client.api.commits, 1);
      expect(await client.api.getFile(uri), isNull);
      await close();
      file = snapshot;
      open();
      await client.api.store.prepareSync();
      expect((await echo())?.status, mx.EventStatus.error);
      expect(await client.api.getFile(uri), bytes);
      expect(await db.outboxDao.pending(_id), isEmpty);
    },
  );
}
