// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Native local backup storage: `{supportDir}/backups/{accountId}/`.
// Keeps the newest [kBackupKeepCount] archives per account (monocles daily
// backup rotation).

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const int kBackupKeepCount = 7;

bool get isBackupStorageSupported => true;

class BackupFileEntry {
  const BackupFileEntry({
    required this.path,
    required this.name,
    required this.accountId,
    required this.savedAt,
    required this.size,
  });

  final String path;
  final String name;
  final String accountId;
  final DateTime savedAt;
  final int size;
}

String _safeId(String raw) {
  final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9._@-]'), '_');
  return cleaned.isEmpty ? 'account' : cleaned;
}

Future<Directory> _rootDir() async {
  final root = await getApplicationSupportDirectory();
  final dir = Directory(p.join(root.path, 'backups'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<Directory> _accountDir(String accountId) async {
  final root = await _rootDir();
  final dir = Directory(p.join(root.path, _safeId(accountId)));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<BackupFileEntry> writeBackupFile({
  required String accountId,
  required String fileName,
  required Uint8List bytes,
  DateTime? savedAt,
}) async {
  final dir = await _accountDir(accountId);
  final target = File(p.join(dir.path, _safeFileName(fileName)));
  final tmp = File('${target.path}.tmp');
  await tmp.writeAsBytes(bytes, flush: true);
  await tmp.rename(target.path);
  final stat = await target.stat();
  await _prune(dir, keep: kBackupKeepCount);
  return BackupFileEntry(
    path: target.path,
    name: p.basename(target.path),
    accountId: accountId,
    savedAt: savedAt ?? stat.modified.toLocal(),
    size: bytes.length,
  );
}

String _safeFileName(String name) {
  final base = p.basename(name).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return base.isEmpty ? 'backup.json' : base;
}

Future<void> _prune(Directory dir, {required int keep}) async {
  final entries = await _listDir(dir, '');
  entries.sort((a, b) => b.savedAt.compareTo(a.savedAt));
  for (final old in entries.skip(keep)) {
    try {
      await File(old.path).delete();
    } catch (_) {}
  }
}

Future<List<BackupFileEntry>> _listDir(Directory dir, String accountId) async {
  if (!await dir.exists()) return [];
  final out = <BackupFileEntry>[];
  await for (final entity in dir.list(followLinks: false)) {
    if (entity is! File) continue;
    final name = p.basename(entity.path);
    if (!name.endsWith('.json')) continue;
    try {
      final stat = await entity.stat();
      out.add(
        BackupFileEntry(
          path: entity.path,
          name: name,
          accountId: accountId,
          savedAt: stat.modified.toLocal(),
          size: stat.size,
        ),
      );
    } catch (_) {}
  }
  out.sort((a, b) => b.savedAt.compareTo(a.savedAt));
  return out;
}

Future<List<BackupFileEntry>> listBackupFiles({String? accountId}) async {
  final root = await _rootDir();
  if (accountId != null) {
    final dir = Directory(p.join(root.path, _safeId(accountId)));
    return _listDir(dir, accountId);
  }
  final out = <BackupFileEntry>[];
  await for (final entity in root.list(followLinks: false)) {
    if (entity is! Directory) continue;
    out.addAll(await _listDir(entity, p.basename(entity.path)));
  }
  out.sort((a, b) => b.savedAt.compareTo(a.savedAt));
  return out;
}

Future<Uint8List?> readBackupFile(String path) async {
  try {
    final file = File(path);
    if (!await file.exists()) return null;
    return await file.readAsBytes();
  } catch (_) {
    return null;
  }
}
