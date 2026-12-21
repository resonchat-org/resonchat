// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/migration/history_format.dart';
import 'package:resonchat/persistence/database.dart';

const String kMigrationAppVersion = '0.0.7';

DateTime? _parseStamp(Object? raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw.toUtc();
  if (raw is int) {
    return DateTime.fromMillisecondsSinceEpoch(raw * 1000, isUtc: true);
  }
  if (raw is num) {
    return DateTime.fromMillisecondsSinceEpoch(
      (raw * 1000).round(),
      isUtc: true,
    );
  }
  if (raw is String) return DateTime.tryParse(raw)?.toUtc();
  return null;
}

HistoryValue? _historyCell(HistoryColumn column, Object? raw) {
  if (raw == null) {
    if (column.nullable) return null;
    return switch (column.kind) {
      HistoryColumnKind.text => const HistoryText(''),
      HistoryColumnKind.integer => const HistoryNumber(0),
      HistoryColumnKind.flag => const HistoryFlag(false),
      HistoryColumnKind.stamp => HistoryStamp(
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      ),
    };
  }
  return switch (column.kind) {
    HistoryColumnKind.text => HistoryText(raw is String ? raw : '$raw'),
    HistoryColumnKind.integer => HistoryNumber(
      raw is int ? raw : (raw as num).toInt(),
    ),
    HistoryColumnKind.flag => HistoryFlag(
      raw == true || raw == 1 || raw == '1' || raw == 'true',
    ),
    HistoryColumnKind.stamp => HistoryStamp(
      _parseStamp(raw) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    ),
  };
}

/// Use a keyset cursor so only one page is retained even for large accounts.
Stream<({HistoryTable table, List<HistoryRow> rows, List<String> paths})>
historyPages(AppDatabase db) async* {
  for (final table in HistoryTable.values) {
    final spec = historySpecOf(table);
    int? cursor;
    while (true) {
      final page = await db
          .customSelect(
            'SELECT rowid AS migration_id,* FROM ${table.tableName} '
            "${cursor == null ? '' : 'WHERE rowid > ?'} ORDER BY rowid LIMIT 128",
            variables: [if (cursor != null) Variable(cursor)],
          )
          .get();
      if (page.isEmpty) break;
      cursor = page.last.read<int>('migration_id');
      final rows = <HistoryRow>[];
      final paths = <String>[];
      for (final raw in page) {
        final data = raw.data;
        if (table == HistoryTable.meta) {
          final key = data['key'];
          if (key is! String || !spec.allowsMetaKey(key)) continue;
        }
        rows.add({
          for (final column in spec.columns)
            column.name: _historyCell(column, data[column.name]),
        });
        if (table == HistoryTable.messages) {
          paths.add(data['local_path'] as String);
        }
      }
      if (rows.isNotEmpty) yield (table: table, rows: rows, paths: paths);
    }
  }
}

Object? _sqlValue(HistoryValue? value) => switch (value) {
  null => null,
  HistoryText(:final value) => value,
  HistoryNumber(:final value) => value,
  HistoryFlag(:final value) => value ? 1 : 0,
  HistoryStamp(:final value) => value.toUtc().millisecondsSinceEpoch ~/ 1000,
};

// Only the original device owns the transport queue. Imported pending
// messages must be explicitly retried instead of showing a permanent spinner.
int importedSendStatus(int status) =>
    MessageSendStatus.isPending(status) ? MessageSendStatus.sendFailed : status;

/// Native and CEB imports share message identity. Two identical messages
/// from the same second may have different room-assigned IDs. Only backfill
/// an absent ID, never replace a different one.
Future<Message?> matchImportedMessage(
  AppDatabase db, {
  required String chat,
  required String sender,
  required String stanzaId,
  required String roomId,
  required DateTime timestamp,
  required String body,
}) async {
  if (roomId.isNotEmpty) {
    final exact = await db.messageWithRoomId(chat, roomId);
    if (exact != null && exact.sender == sender) return exact;
  }
  final query = db.select(db.messages)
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
    await (db.update(db.messages)..where((m) => m.id.equals(row.id))).write(
      MessagesCompanion(roomStanzaId: Value(roomId)),
    );
  }
  return row;
}

/// Inserts the rows of [archive] into [db], skipping messages already present
/// by chat, sender and message identifiers. Returns the number of rows written.
Future<int> restoreHistoryInto(
  AppDatabase db,
  HistoryArchive archive, {
  Future<String?> Function(int, String?)? attachment,
}) {
  return db.transaction(() async {
    var written = 0;
    for (final table in HistoryTable.values) {
      final spec = historySpecOf(table);
      final cols = spec.columns.map((c) => c.name).toList(growable: false);
      final placeholders = List.filled(cols.length, '?').join(', ');
      final sql =
          'INSERT OR IGNORE INTO ${spec.table.tableName} '
          '(${cols.join(', ')}) VALUES ($placeholders)';
      var index = -1;
      for (final row in archive.rowsOf(table)) {
        index++;
        final args = [for (final c in cols) _sqlValue(row[c])];
        if (table == HistoryTable.messages) {
          final status = cols.indexOf('send_status');
          args[status] = importedSendStatus(args[status] as int);
          final existing = await matchImportedMessage(
            db,
            chat: (row['chat_jid'] as HistoryText).value,
            sender: (row['sender'] as HistoryText).value,
            stanzaId: (row['stanza_id'] as HistoryText).value,
            roomId: (row['room_stanza_id'] as HistoryText).value,
            timestamp: (row['timestamp'] as HistoryStamp).value,
            body: (row['body'] as HistoryText).value,
          );
          final local = await attachment?.call(index, existing?.localPath);
          if (existing != null) {
            if (local != null) await db.setMessageLocalPath(existing.id, local);
            continue;
          }
          if (local != null) {
            await db.customStatement(
              'INSERT INTO messages (${cols.join(', ')},local_path) VALUES ($placeholders,?)',
              [...args, local],
            );
            written++;
            continue;
          }
        }
        await db.customStatement(sql, args);
        written += (await db.customSelect('SELECT changes() as n').getSingle())
            .read<int>('n');
      }
    }
    return written;
  });
}
