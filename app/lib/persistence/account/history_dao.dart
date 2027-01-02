// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/history_schema.dart';

/// Only the built-in backup schema supplies SQL identifiers. Archive values
/// are bound parameters, never table or column names.
class HistoryDao extends DatabaseAccessor<AccountDatabase> {
  HistoryDao(super.db);

  Future<List<QueryRow>> page(HistoryTable table, int? cursor) {
    final attachment = table == HistoryTable.messages
        ? ", COALESCE((SELECT path FROM message_downloads WHERE chat=messages.chat_jid AND event=CAST(messages.id AS TEXT)),'') AS local_path"
        : '';
    return customSelect(
      'SELECT rowid AS migration_id,*$attachment FROM ${table.tableName} '
      "${cursor == null ? '' : 'WHERE rowid > ?'} ORDER BY rowid LIMIT 128",
      variables: [if (cursor != null) Variable(cursor)],
    ).get();
  }

  Future<int> insertRow(
    HistoryTable table,
    List<Object?> values, {
    String? localPath,
  }) async {
    final columns = historySpecOf(table).columns.map((c) => c.name);
    final placeholders = List.filled(columns.length, '?').join(', ');
    if (localPath != null) {
      if (table != HistoryTable.messages) throw ArgumentError.value(table);
      await customStatement(
        'INSERT INTO messages (${columns.join(', ')}) VALUES ($placeholders)',
        values,
      );
      final id = (await customSelect(
        'SELECT last_insert_rowid() AS id',
      ).getSingle()).read<int>('id');
      final chat = values[columns.toList().indexOf('chat_jid')] as String;
      await attachedDatabase.downloadsDao.put(
        xmppDownloadKey(chat, id),
        localPath,
      );
      return 1;
    }
    await customStatement(
      'INSERT OR IGNORE INTO ${table.tableName} (${columns.join(', ')}) VALUES ($placeholders)',
      values,
    );
    return (await customSelect(
      'SELECT changes() AS n',
    ).getSingle()).read<int>('n');
  }

  /// Native and CEB imports share message identity. Two identical messages
  /// from the same second may have different room-assigned IDs. Only backfill
  /// an absent ID, never replace a different one.
  Future<Message?> matchImportedMessage({
    required String chat,
    required String sender,
    required String stanzaId,
    required String roomId,
    required DateTime timestamp,
    required String body,
  }) async {
    if (roomId.isNotEmpty) {
      final exact = await attachedDatabase.messagesDao.messageWithRoomId(
        chat,
        roomId,
      );
      if (exact != null && exact.sender == sender) return exact;
    }
    final query = select(attachedDatabase.messages)
      ..where(
        (m) =>
            m.chatJid.equals(chat) &
            m.sender.equals(sender) &
            m.timestamp.equals(timestamp) &
            m.stanzaId.equals(stanzaId),
      )
      ..limit(1);
    if (roomId.isNotEmpty) query.where((m) => m.roomStanzaId.equals(''));
    if (stanzaId.isEmpty) query.where((m) => m.body.equals(body));
    final row = await query.getSingleOrNull();
    if (row != null && roomId.isNotEmpty) {
      await (update(attachedDatabase.messages)
            ..where((m) => m.id.equals(row.id)))
          .write(MessagesCompanion(roomStanzaId: Value(roomId)));
    }
    return row;
  }

  Future<void> importConversation(
    String jid,
    String title,
    bool group,
    int created,
  ) => customStatement(
    'INSERT OR IGNORE INTO chats (jid,title,is_group,last_activity) VALUES (?,?,?,?)',
    [jid, title, group ? 1 : 0, created],
  );

  Future<int> importMessage({
    required String jid,
    required String id,
    required String sender,
    required int stamp,
    required String roomId,
    required String body,
    required bool incoming,
    required int status,
    required String encryption,
    required String path,
    required String name,
    required String url,
  }) async {
    final rowId = await customInsert(
      'INSERT INTO messages (chat_jid,stanza_id,sender,timestamp,room_stanza_id,body,incoming,send_status,enc_mode,media_name,media_url) '
      'VALUES (?,?,?,?,?,?,?,?,?,?,?)',
      variables: [
        Variable(jid),
        Variable(id),
        Variable(sender),
        Variable(stamp),
        Variable(roomId),
        Variable(body),
        Variable(incoming ? 1 : 0),
        Variable(status),
        Variable(encryption),
        Variable(name),
        Variable(url),
      ],
    );
    if (path.isNotEmpty) {
      await attachedDatabase.downloadsDao.put(
        xmppDownloadKey(jid, rowId),
        path,
      );
    }
    await customStatement(
      'UPDATE chats SET last_activity=max(last_activity,?) WHERE jid=?',
      [stamp, jid],
    );
    return rowId;
  }
}
