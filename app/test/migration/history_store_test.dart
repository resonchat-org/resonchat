// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/migration/history_format.dart';
import 'package:resonchat/migration/history_store.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/history_schema.dart';

void main() {
  late AccountDatabase source;
  late AccountDatabase target;

  setUp(() {
    source = AccountDatabase(NativeDatabase.memory());
    target = AccountDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await source.close();
    await target.close();
  });

  Future<void> seed(AccountDatabase db) async {
    await db.conversationsDao.upsertChat(
      'bob@example.org',
      title: 'Bob',
      at: DateTime(2026, 1, 2),
    );
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('me'),
        stanzaId: const Value('stanza-1'),
        roomStanzaId: const Value('room-1'),
        readBy: const Value('["alice"]'),
        forwardFromJid: const Value('source@example.org'),
        forwardAuthor: const Value('Alice'),
        forwardBody: const Value('forwarded text'),
        forwardOriginId: const Value('original'),
        forwardStamp: Value(DateTime(2025, 12, 31)),
        body: const Value('hello encrypted world'),
        timestamp: Value(DateTime(2026, 1, 2, 10)),
        incoming: const Value(false),
        encMode: const Value('OM'),
        sendStatus: const Value(MessageSendStatus.unsend),
      ),
    );
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('bob@example.org'),
        stanzaId: const Value('stanza-2'),
        retracted: const Value(true),
        retractedBy: const Value('moderator'),
        retractedReason: const Value('duplicate'),
        body: const Value('reply'),
        timestamp: Value(DateTime(2026, 1, 2, 10, 1)),
        incoming: const Value(true),
      ),
    );
    await db.messagesDao.setReactions(
      chatJid: 'bob@example.org',
      targetId: 'stanza-1',
      reactor: 'bob@example.org',
      emojis: const ['👍'],
    );
    await db.draftsDao.setDraft('bob@example.org', 'unfinished draft');
    await db.metadataDao.setMetaValue('pm:stanza-1', 'original nick');
    await db.metadataDao.setMetaValue('omemo_sealed_key', 'must-never-leave');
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

  test('same-second room messages keep distinct server IDs across repeated imports', () async {
    const chat = 'room@example.org';
    await source.conversationsDao.upsertChat(chat, isGroup: true);
    await (source.update(source.chats)..where((c) => c.jid.equals(chat))).write(
      const ChatsCompanion(notifyExcept: Value('["alice"]')),
    );
    for (final roomId in ['one', 'two']) {
      await source.messagesDao.insertMessageRow(
        MessagesCompanion(
          chatJid: const Value(chat),
          sender: const Value('alice'),
          body: const Value('ok'),
          incoming: const Value(true),
          timestamp: Value(DateTime(2026)),
          roomStanzaId: Value(roomId),
        ),
      );
    }
    final archive = await fixture();
    await restoreHistoryInto(target, archive);
    await restoreHistoryInto(target, archive);
    expect(
      (await target.conversationsDao.getChat(chat))!.notifyExcept,
      '["alice"]',
    );
    expect(
      (await target.messagesDao.watchMessages(chat).first).map(
        (m) => m.roomStanzaId,
      ),
      ['one', 'two'],
    );
  });

  test('restore round-trips into a fresh database exactly once', () async {
    await seed(source);
    final archive = await fixture();
    final first = await restoreHistoryInto(target, archive);
    expect(first, greaterThan(0));

    final chats = await target.conversationsDao.watchChats().first;
    expect(chats.single.jid, 'bob@example.org');
    expect(chats.single.title, 'Bob');
    final messages = await target.messagesDao
        .watchMessages('bob@example.org')
        .first;
    expect(messages, hasLength(2));
    expect(messages.first.body, 'hello encrypted world');
    expect(messages.first.roomStanzaId, 'room-1');
    expect(messages.first.sendStatus, MessageSendStatus.sendFailed);
    expect(messages.first.readBy, '["alice"]');
    expect(messages.first.forwardFromJid, 'source@example.org');
    expect(messages.first.forwardAuthor, 'Alice');
    expect(messages.first.forwardBody, 'forwarded text');
    expect(messages.first.forwardOriginId, 'original');
    expect(messages.first.forwardStamp, DateTime(2025, 12, 31));
    expect(messages.last.retractedBy, 'moderator');
    expect(messages.last.retractedReason, 'duplicate');
    expect(messages.first.timestamp, DateTime(2026, 1, 2, 10));
    expect(
      await target.metadataDao.metaValue('draft:bob@example.org'),
      'unfinished draft',
    );
    expect(await target.metadataDao.metaValue('omemo_sealed_key'), isNull);
    expect(await target.metadataDao.metaValue('pm:stanza-1'), 'original nick');

    // Restoring the same archive again must not duplicate messages.
    final second = await restoreHistoryInto(target, archive);
    final after = await target.messagesDao
        .watchMessages('bob@example.org')
        .first;
    expect(after, hasLength(2));
    expect(second, lessThan(first));
  });
}
