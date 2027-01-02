// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/media_store.dart';

void main() {
  late AccountDatabase db;
  late DownloadsDao dao;
  setUp(() {
    db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    dao = db.downloadsDao;
  });

  test(
    'a shared download keeps its metadata after the first reference changes',
    () async {
      const first = (chat: 'a', event: '1');
      const second = (chat: 'b', event: '2');
      await dao.put(first, 'shared', facts: (size: 25, durationMs: 3500));
      await db.mediaCache.record('shared', width: 10, height: 20);
      await dao.put(second, 'shared');
      await dao.put(first, 'new');
      final files = await db.select(db.messageDownloads).get();
      final kept = files.singleWhere((row) => row.chat == 'b');
      expect(
        (kept.size, kept.durationMs, kept.width, kept.height),
        (25, 3500, 10, 20),
      );
      expect(files.singleWhere((row) => row.chat == 'a').size, isNull);
    },
  );

  test(
    'event keys are scoped to a chat and pages include each path once',
    () async {
      await db.transaction(() async {
        for (var i = 0; i < 257; i++) {
          await dao.put((chat: '!room$i:test', event: 'same'), 'path$i');
        }
      });
      const first = (chat: '!room0:test', event: 'same');
      await dao.put(first, 'updated');
      expect(await dao.paths(first.chat), {'same': 'updated'});
      expect(await dao.paths('!room1:test'), {'same': 'path1'});
      final pages = await dao.pages().toList();
      expect(pages.map((page) => page.length), [128, 128, 1]);
      expect(
        pages.expand((page) => page).map((row) => row.path).toSet(),
        hasLength(257),
      );
      await dao.removePaths({'updated'});
      expect(await dao.path(first), isNull);
      expect(await dao.clear(), hasLength(256));
      expect(await dao.pages().toList(), isEmpty);
    },
  );

  test('competing downloads keep one file and a failed claim releases its candidate', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final dir = await Directory('${root.path}/media').create();
    final media = MediaStore(supportDirectory: () async => root);
    const key = (chat: 'a', event: '1');
    final files = [
      for (final name in ['first', 'second', 'failed'])
        await File('${dir.path}/rc2_$name').create(),
    ];
    final results = await Future.wait([
      for (final file in files.take(2)) dao.attach(media, file.path, () => key),
    ]);
    final retained = await dao.path(key);
    expect(results, [retained, retained]);
    expect(files.take(2).where((f) => f.existsSync()).single.path, retained);
    await expectLater(
      dao.attach(media, files.last.path, () => throw StateError('closed')),
      throwsStateError,
    );
    expect(files.last.existsSync(), isFalse);
    expect(await dao.path(key), retained);
  });
}
