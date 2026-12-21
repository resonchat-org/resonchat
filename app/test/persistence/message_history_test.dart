// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/database.dart';

void main() {
  const id = 'alice@example.org';
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.upsertChat(id);
  });
  tearDown(() => db.close());

  test('only the last reference releases a cached attachment', () async {
    for (final chat in [id, 'other']) {
      await db.upsertChat(chat);
      await db.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: chat,
          sender: 'me',
          body: 'file',
          incoming: false,
          localPath: const Value('shared'),
        ),
      );
    }
    expect((await db.clearChatMessages(id)).paths, isEmpty);
    expect((await db.deleteChat('other')).paths, ['shared']);
  });

  for (final action in ['clear', 'delete', 'expire']) {
    test('$action removes related data only for affected messages', () async {
      final cutoff = DateTime(2026);
      for (final jid in [id, 'other']) {
        await db.upsertChat(jid);
        await db.insertMessageRow(
          MessagesCompanion.insert(
            chatJid: jid,
            sender: 'me',
            body: 'body',
            incoming: false,
            stanzaId: const Value('m'),
            roomStanzaId: const Value('r'),
            timestamp: Value(jid == id ? DateTime(2025) : cutoff),
          ),
        );
        await db.customStatement(
          "INSERT INTO reactions(chat_jid,target_id,emoji,reactor) VALUES (?, 'm','x','me')",
          [jid],
        );
        await db.customStatement(
          "INSERT INTO pending_corrections(chat_jid,target_id,body,corrected_at) VALUES (?, 'm','edit',?)",
          [jid, jid == id ? 1 : cutoff.millisecondsSinceEpoch ~/ 1000],
        );
        for (final table in ['peer_trans_candidates', 'pending_peer_trans']) {
          await db.customStatement(
            "INSERT INTO $table (chat_jid,parent_id,lang,body,priority,sender,supplement_id,timestamp) VALUES (?, 'r','en','text',1,'me','s',1)",
            [jid],
          );
        }
      }
      switch (action) {
        case 'clear':
          await db.clearChatMessages(id);
        case 'delete':
          await db.deleteChat(id);
        case 'expire':
          await db.expireMessagesOlderThan(cutoff);
      }
      for (final table in [
        'reactions',
        'pending_corrections',
        'peer_trans_candidates',
        'pending_peer_trans',
        'messages',
      ]) {
        final rows = await db.customSelect('SELECT chat_jid FROM $table').get();
        expect(rows.map((r) => r.read<String>('chat_jid')), [
          'other',
        ], reason: table);
      }
    });
  }

  test(
    'history retains previous versions and receipts until deletion',
    () async {
      await db.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'original',
          incoming: false,
          stanzaId: const Value('id'),
          sendStatus: const Value(MessageSendStatus.waiting),
        ),
      );
      final row = (await db.messageWithStanzaId(id, 'id'))!;
      await db.updateSendStatus(id, 'id', MessageSendStatus.send);
      await db.updateSendStatus(id, 'id', MessageSendStatus.sendReceived);
      for (final body in ['second', 'third']) {
        await db.updateMessageRow(
          row.id,
          MessagesCompanion(body: Value(body), editedAt: Value(DateTime.now())),
        );
      }
      final values = await db.messageHistory(row.id);
      expect(values.map((v) => v.value), [
        '${MessageSendStatus.send}',
        '${MessageSendStatus.sendReceived}',
        'original',
        'second',
      ]);
      await db.clearChatMessages(id);
      expect(await db.messageHistory(row.id), isEmpty);
    },
  );
}
