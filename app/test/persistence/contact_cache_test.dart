// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/local_cache.dart';

void main() {
  test('notes survive reopening, replacement removes stale peers and eviction respects other metadata', () async {
    final directory = await Directory.systemTemp.createTemp();
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/account.sqlite');
    final first = AccountDatabase(NativeDatabase(file));
    await first.cacheDao.cacheContactNotes({
      'alice@test': 'Hello',
      'bob@test': 'keep',
    });
    await first.close();
    final db = AccountDatabase(NativeDatabase(file));
    addTearDown(db.close);
    expect(await db.cacheDao.cachedContactNote('Alice@test'), 'Hello');
    await db.cacheDao.cacheContactNotes({'bob@test': 'keep'});
    expect(await db.cacheDao.cachedContactNote('alice@test'), isEmpty);
    await db.metadataDao.setMetaValue('unrelated', 'ok');
    expect(await CacheGroup.annotations.usage(db), greaterThan(0));
    await CacheGroup.annotations.evict(db, 1);
    expect(await db.cacheDao.cachedContactNote('bob@test'), isNull);
    expect(await db.metadataDao.metaValue('unrelated'), 'ok');
  });

  testWidgets('concurrent reads share work, expire and retry after failure', (
    tester,
  ) async {
    final cache = SessionCache<String, int?>(now: tester.binding.clock.now);
    var count = 0;
    Future<int?> read() => cache.read('a', () async => ++count);
    expect(await Future.wait([read(), read()]), [1, 1]);
    await tester.pump(const Duration(seconds: 61));
    expect(await read(), 2);
    cache.invalidate('a');
    await expectLater(
      cache.read('a', () async => throw StateError('offline')),
      throwsStateError,
    );
    expect(await read(), 3);
    await tester.pump(const Duration(seconds: 61));
  });
}
