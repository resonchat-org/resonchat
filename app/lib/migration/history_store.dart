// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/migration/history_format.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/history_schema.dart';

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
historyPages(AccountDatabase db) async* {
  for (final table in HistoryTable.values) {
    final spec = historySpecOf(table);
    int? cursor;
    while (true) {
      final page = await db.historyDao.page(table, cursor);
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

/// Inserts the rows of [archive] into [db], skipping messages already present
/// by chat, sender and message identifiers. Returns the number of rows written.
Future<int> restoreHistoryInto(
  AccountDatabase db,
  HistoryArchive archive, {
  Future<String?> Function(int, String?)? attachment,
}) {
  return db.transaction(() async {
    var written = 0;
    for (final table in HistoryTable.values) {
      final spec = historySpecOf(table);
      final cols = spec.columns.map((c) => c.name).toList(growable: false);
      var index = -1;
      for (final row in archive.rowsOf(table)) {
        index++;
        final args = [for (final c in cols) _sqlValue(row[c])];
        if (table == HistoryTable.messages) {
          final status = cols.indexOf('send_status');
          args[status] = importedSendStatus(args[status] as int);
          final existing = await db.historyDao.matchImportedMessage(
            chat: (row['chat_jid'] as HistoryText).value,
            sender: (row['sender'] as HistoryText).value,
            stanzaId: (row['stanza_id'] as HistoryText).value,
            roomId: (row['room_stanza_id'] as HistoryText).value,
            timestamp: (row['timestamp'] as HistoryStamp).value,
            body: (row['body'] as HistoryText).value,
          );
          final local = await attachment?.call(
            index,
            existing == null
                ? null
                : await db.downloadsDao.path(existing.downloadKey),
          );
          if (existing != null) {
            if (local != null) {
              await db.downloadsDao.put(existing.downloadKey, local);
            }
            continue;
          }
          if (local != null) {
            written += await db.historyDao.insertRow(
              table,
              args,
              localPath: local,
            );
            continue;
          }
        }
        written += await db.historyDao.insertRow(table, args);
      }
    }
    return written;
  });
}
