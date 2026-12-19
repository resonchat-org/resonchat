// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Bridges the validated backup format to the live per-account database and to
// daily local files. The format layer owns what may be exported; this file
// only reads the allow-listed tables and writes them back in restore order.

import 'dart:async';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/persistence/backup_format.dart';
import 'package:resonchat/persistence/backup_storage.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';

const String kBackupAppVersion = '0.0.6';

final _log = Logger('BackupService');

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

BackupValue? _backupCell(BackupColumn column, Object? raw) {
  if (raw == null) {
    if (column.nullable) return null;
    return switch (column.kind) {
      BackupColumnKind.text => const BackupText(''),
      BackupColumnKind.integer => const BackupNumber(0),
      BackupColumnKind.flag => const BackupFlag(false),
      BackupColumnKind.stamp => BackupStamp(
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      ),
    };
  }
  return switch (column.kind) {
    BackupColumnKind.text => BackupText(raw is String ? raw : '$raw'),
    BackupColumnKind.integer => BackupNumber(
      raw is int ? raw : (raw as num).toInt(),
    ),
    BackupColumnKind.flag => BackupFlag(
      raw == true || raw == 1 || raw == '1' || raw == 'true',
    ),
    BackupColumnKind.stamp => BackupStamp(
      _parseStamp(raw) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    ),
  };
}

/// Reads every allow-listed table from [db] into backup rows.
Future<Map<BackupTable, List<BackupRow>>> collectBackupTables(
  AppDatabase db,
) async {
  final out = <BackupTable, List<BackupRow>>{};
  for (final table in BackupTable.values) {
    final spec = backupSpecOf(table);
    final result = await db
        .customSelect('SELECT * FROM ${spec.table.tableName}')
        .get();
    final rows = <BackupRow>[];
    for (final raw in result) {
      final data = raw.data;
      if (table == BackupTable.meta) {
        final key = data['key'];
        if (key is! String || !spec.allowsMetaKey(key)) continue;
      }
      final row = <String, BackupValue?>{};
      for (final column in spec.columns) {
        row[column.name] = _backupCell(column, data[column.name]);
      }
      rows.add(row);
    }
    out[table] = rows;
  }
  return out;
}

/// Encodes one account database into a validated backup archive.
Future<Uint8List> encodeDatabaseBackup(
  AppDatabase db, {
  required String accountJid,
  DateTime? createdAt,
}) async {
  final tables = await collectBackupTables(db);
  return encodeBackupBytes(
    tables: tables,
    appVersion: kBackupAppVersion,
    accountJid: accountJid,
    createdAt: createdAt,
  );
}

Object? _sqlValue(BackupValue? value) => switch (value) {
  null => null,
  BackupText(:final value) => value,
  BackupNumber(:final value) => value,
  BackupFlag(:final value) => value ? 1 : 0,
  BackupStamp(:final value) => value.toUtc().millisecondsSinceEpoch ~/ 1000,
};

/// Inserts the rows of [archive] into [db], skipping messages already present
/// by (chat, stanza id, sender, timestamp). Returns the number of rows written.
Future<int> restoreBackupInto(AppDatabase db, BackupArchive archive) {
  return db.transaction(() async {
    var written = 0;
    for (final table in BackupTable.values) {
      final spec = backupSpecOf(table);
      final cols = spec.columns.map((c) => c.name).toList(growable: false);
      final placeholders = List.filled(cols.length, '?').join(', ');
      final sql =
          'INSERT OR REPLACE INTO ${spec.table.tableName} '
          '(${cols.join(', ')}) VALUES ($placeholders)';
      for (final row in archive.rowsOf(table)) {
        final args = [for (final c in cols) _sqlValue(row[c])];
        if (table == BackupTable.messages) {
          final stanza = row['stanza_id'];
          final sid = stanza is BackupText ? stanza.value : '';
          if (sid.isNotEmpty) {
            final existing = await db
                .customSelect(
                  'SELECT 1 FROM messages WHERE chat_jid = ? AND stanza_id = ? '
                  'AND sender = ? AND timestamp = ? LIMIT 1',
                  variables: [
                    Variable<String>(
                      row['chat_jid'] is BackupText
                          ? (row['chat_jid'] as BackupText).value
                          : '',
                    ),
                    Variable<String>(sid),
                    Variable<String>(
                      row['sender'] is BackupText
                          ? (row['sender'] as BackupText).value
                          : '',
                    ),
                    Variable<int>((_sqlValue(row['timestamp']) as int?) ?? 0),
                  ],
                )
                .get();
            if (existing.isNotEmpty) continue;
          }
        }
        await db.customStatement(sql, args);
        written++;
      }
    }
    return written;
  });
}

String _dateKey(DateTime now) {
  final local = now.toLocal();
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '${local.year}-$m-$d';
}

String _stampKey(DateTime now) {
  final local = now.toLocal();
  final h = local.hour.toString().padLeft(2, '0');
  final min = local.minute.toString().padLeft(2, '0');
  final s = local.second.toString().padLeft(2, '0');
  return '${_dateKey(local)}_$h$min$s';
}

/// Writes a backup now (manual button). Always creates a new timestamped file.
Future<BackupFileEntry> createBackupNow({
  required String accountId,
  required String accountJid,
  required AppDatabase db,
  DateTime? now,
}) async {
  final at = now ?? DateTime.now();
  final bytes = await encodeDatabaseBackup(
    db,
    accountJid: accountJid,
    createdAt: at,
  );
  return writeBackupFile(
    accountId: accountId,
    fileName: 'backup-${_stampKey(at)}.json',
    bytes: bytes,
    savedAt: at,
  );
}

/// Writes today's backup for [accountId] unless one already exists for today.
/// Returns the written entry, or null when today's backup is already present.
Future<BackupFileEntry?> ensureDailyBackup({
  required String accountId,
  required String accountJid,
  required AppDatabase db,
  DateTime? now,
}) async {
  if (!isBackupStorageSupported) return null;
  final at = now ?? DateTime.now();
  final today = _dateKey(at);
  final existing = await listBackupFiles(accountId: accountId);
  for (final entry in existing) {
    if (entry.name.startsWith('daily-$today')) return null;
  }
  final bytes = await encodeDatabaseBackup(
    db,
    accountJid: accountJid,
    createdAt: at,
  );
  return writeBackupFile(
    accountId: accountId,
    fileName: 'daily-$today.json',
    bytes: bytes,
    savedAt: at,
  );
}

/// Runs the daily backup for every active account when the pref is enabled.
Future<int> runDailyBackups(
  AccountHub hub, {
  DateTime? now,
  bool force = false,
}) async {
  if (!isBackupStorageSupported) return 0;
  if (!force && !await appPrefs.dailyBackupEnabled()) return 0;
  var written = 0;
  for (final account in hub.accounts) {
    if (!account.enabled) continue;
    if (hub.session(account.id) == null) continue;
    try {
      final entry = await ensureDailyBackup(
        accountId: account.id,
        accountJid: account.userId,
        db: hub.database(account.id),
        now: now,
      );
      if (entry != null) written++;
    } catch (e, st) {
      _log.warning('Daily backup failed for ${account.id}', e, st);
    }
  }
  return written;
}

/// Schedules a daily backup run shortly after local midnight while the app
/// stays alive. Call [start] once during boot and [dispose] on shutdown.
class DailyBackupScheduler {
  DailyBackupScheduler(this.hub);

  final AccountHub hub;
  Timer? _timer;
  bool _disposed = false;

  void start() {
    _arm();
  }

  void _arm() {
    if (_disposed) return;
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1, 0, 5);
    final delay = next.difference(now);
    _timer = Timer(delay.isNegative ? const Duration(minutes: 1) : delay, () {
      unawaited(runDailyBackups(hub, force: true));
      _arm();
    });
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
