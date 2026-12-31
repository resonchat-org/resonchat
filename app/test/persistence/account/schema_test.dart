// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';

void main() {
  test('fresh databases install the complete version 1 schema', () async {
    final account = AccountDatabase(NativeDatabase.memory());
    final global = GlobalDatabase(NativeDatabase.memory());
    addTearDown(account.close);
    addTearDown(global.close);
    for (final db in [account, global]) {
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), 1);
    }
    final names = await account
        .customSelect('SELECT name FROM sqlite_master')
        .map((r) => r.read<String>('name'))
        .get();
    expect(
      names,
      containsAll([
        'matrix_state',
        'matrix_events',
        'message_history',
        'remember_status',
        'queued_files',
        'outgoing_jobs',
        'call_records',
        'forget_queued_file',
        'avatar_cache',
        'timeline_order',
        'forget_sticker_resource',
      ]),
    );
    expect(await account.stickersDao.stickerAlbumsQuery().get(), hasLength(1));
    expect(await global.accountsDao.isEmpty, isTrue);
  });

  test(
    'a failed queue write rolls back the attachment and keeps the draft',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const id = 'chat';
      await db.draftsDao.setDraft(id, 'new');
      await db.outboxDao.enqueue(outgoingJob(id, 'tx', 'first'));
      await expectLater(
        db.outboxDao.enqueue(
          outgoingJob(id, 'tx', 'new', hasFile: true),
          bytes: [1],
          submittedDraft: 'new',
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(await db.outboxDao.queuedFile(id, 'tx'), isNull);
      expect(await db.draftsDao.draft(id), 'new');
      expect((await db.outboxDao.pending(id)).single.body, 'first');
    },
  );
}
