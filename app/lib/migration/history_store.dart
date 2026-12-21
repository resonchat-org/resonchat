// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart';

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

/// Inserts the rows of [archive] into [db], skipping messages already present
/// by (chat, stanza id, sender, timestamp). Returns the number of rows written.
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
          final stanza = row['stanza_id'];
          final sid = stanza is HistoryText ? stanza.value : '';
          final existing = await db
              .customSelect(
                'SELECT id,local_path FROM messages WHERE chat_jid = ? AND stanza_id = ? '
                'AND sender = ? AND timestamp = ? AND (stanza_id != \'\' OR body = ?) LIMIT 1',
                variables: [
                  Variable<String>(
                    row['chat_jid'] is HistoryText
                        ? (row['chat_jid'] as HistoryText).value
                        : '',
                  ),
                  Variable<String>(sid),
                  Variable<String>(
                    row['sender'] is HistoryText
                        ? (row['sender'] as HistoryText).value
                        : '',
                  ),
                  Variable<int>((_sqlValue(row['timestamp']) as int?) ?? 0),
                  Variable<String>(_sqlValue(row['body']) as String),
                ],
              )
              .get();
          final local = await attachment?.call(
            index,
            existing.firstOrNull?.read<String>('local_path'),
          );
          if (existing.isNotEmpty) {
            if (local != null) {
              await db.customStatement(
                'UPDATE messages SET local_path=? WHERE id=?',
                [local, existing.single.read<int>('id')],
              );
            }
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
