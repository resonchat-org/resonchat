// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/backends.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:resonchat/persistence/connection/database_connection.dart';
import 'package:resonchat/persistence/connection/durable_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';

void main() {
  late Database raw;
  late GlobalDatabase db;
  late Future<void> Function() persist;
  late int releases;
  setUp(() async {
    raw = sqlite3.openInMemory();
    persist = () async {};
    releases = 0;
    final delegate = DurableDatabase(
      NativeDatabase.opened(raw).delegate,
      autocommit: () => raw.autocommit,
      flush: () => persist(),
      release: () async {
        releases++;
      },
    );
    db = GlobalDatabase(DelegatedDatabase(delegate, isSequential: true));
    addTearDown(db.close);
    await db.preferencesDao.setString('test', 'baseline');
  });

  test('interrupted schema work rolls back DDL and version together', () async {
    final version = raw.userVersion;
    await expectLater(
      installSchema(db, () async {
        await db.customStatement('CREATE TABLE partial (id INTEGER)');
        await db.customStatement('PRAGMA user_version = 999');
        throw StateError('interrupted');
      }),
      throwsStateError,
    );
    expect(raw.userVersion, version);
    expect(
      raw.select("SELECT 1 FROM sqlite_master WHERE name='partial'"),
      isEmpty,
    );
  });

  test(
    'commit and subsequent queries wait for separate durable writes',
    () async {
      final entered = Completer<void>();
      final allow = Completer<void>();
      var calls = 0;
      persist = () async {
        if (++calls == 1) {
          entered.complete();
          await allow.future;
        }
      };
      final first = db.transaction(() async {
        await db.preferencesDao.setString('test', 'first');
        await db.preferencesDao.setString('extra', 'value');
        expect(calls, 0);
      });
      await entered.future;
      final second = db.preferencesDao.setString('test', 'second');
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      allow.complete();
      await Future.wait([first, second]);
      expect(calls, 2);
      expect(await db.preferencesDao.getString('test'), 'second');
    },
  );
  test(
    'failed persistence poisons the mirror and close never flushes it',
    () async {
      var attempts = 0;
      persist = () async {
        attempts++;
        throw StateError('quota');
      };
      await expectLater(
        db.preferencesDao.setString('test', 'lost'),
        throwsStateError,
      );
      await expectLater(db.preferencesDao.getString('test'), throwsStateError);
      await expectLater(
        db.preferencesDao.setString('test', 'next'),
        throwsStateError,
      );
      await db.close();
      expect(attempts, 1);
      expect(releases, 0);
    },
  );
}
