// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/migration/history_format.dart';
import 'package:resonchat/migration/history_store.dart';
import 'package:resonchat/persistence/database.dart';

void main() {
  late AppDatabase source;
  late AppDatabase target;

  setUp(() {
    source = AppDatabase(NativeDatabase.memory());
    target = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await source.close();
    await target.close();
  });

  Future<void> seed(AppDatabase db) async {
    await db.upsertChat(
      'bob@example.org',
      title: 'Bob',
      at: DateTime(2026, 1, 2),
    );
    await db.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('me'),
        stanzaId: const Value('stanza-1'),
        body: const Value('hello encrypted world'),
        timestamp: Value(DateTime(2026, 1, 2, 10)),
        incoming: const Value(false),
        encMode: const Value('OM'),
        sendStatus: const Value(3),
      ),
    );
    await db.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('bob@example.org'),
        stanzaId: const Value('stanza-2'),
        body: const Value('reply'),
        timestamp: Value(DateTime(2026, 1, 2, 10, 1)),
        incoming: const Value(true),
      ),
    );
    await db.setReactions(
      chatJid: 'bob@example.org',
      targetId: 'stanza-1',
      reactor: 'bob@example.org',
      emojis: const ['👍'],
    );
    await db.setDraft('bob@example.org', 'unfinished draft');
    await db.setMetaValue('pm:stanza-1', 'original nick');
    await db.setMetaValue('omemo_sealed_key', 'must-never-leave');
  }

  Future<HistoryArchive> fixture() async {
    final tables = <HistoryTable, List<HistoryRow>>{};
    await for (final page in historyPages(source)) {
      (tables[page.table] ??= []).addAll(page.rows);
    }
    final outcome = decodeHistory(
      encodeHistoryBytes(
        tables: tables,
        appVersion: kMigrationAppVersion,
        accountJid: 'me@example.org',
        createdAt: DateTime.utc(2026, 1, 3),
      ),
    );
    expect(outcome, isA<HistoryOk>());
    return outcome.archive!;
  }

  test('export covers allow-listed tables and excludes key material', () async {
    await seed(source);
    final archive = await fixture();
    expect(archive.manifest.accountJid, 'me@example.org');
    expect(archive.manifest.chatCount, 1);
    expect(archive.manifest.messageCount, 2);
    expect(archive.rowsOf(HistoryTable.reactions), hasLength(1));

    final metaKeys = [
      for (final row in archive.rowsOf(HistoryTable.meta))
        (row['key'] as HistoryText).value,
    ];
    expect(metaKeys, contains('draft:bob@example.org'));
    expect(metaKeys, isNot(contains('omemo_sealed_key')));

    // The message body survives, but device-local paths never do.
    final messageCols = kHistoryTables[HistoryTable.messages]!.columns
        .map((c) => c.name)
        .toSet();
    expect(messageCols, isNot(contains('local_path')));
    expect(archive.manifest.newest, DateTime(2026, 1, 2, 10, 1).toUtc());
  });

  test('restore round-trips into a fresh database exactly once', () async {
    await seed(source);
    final archive = await fixture();
    final first = await restoreHistoryInto(target, archive);
    expect(first, greaterThan(0));

    final chats = await target.watchChats().first;
    expect(chats.single.jid, 'bob@example.org');
    expect(chats.single.title, 'Bob');
    final messages = await target.watchMessages('bob@example.org').first;
    expect(messages, hasLength(2));
    expect(messages.first.body, 'hello encrypted world');
    expect(messages.first.timestamp, DateTime(2026, 1, 2, 10));
    expect(await target.metaValue('draft:bob@example.org'), 'unfinished draft');
    expect(await target.metaValue('omemo_sealed_key'), isNull);
    expect(await target.metaValue('pm:stanza-1'), 'original nick');

    // Restoring the same archive again must not duplicate messages.
    final second = await restoreHistoryInto(target, archive);
    final after = await target.watchMessages('bob@example.org').first;
    expect(after, hasLength(2));
    expect(second, lessThan(first));
  });
}
