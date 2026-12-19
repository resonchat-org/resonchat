// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Web has no private support directory for scheduled local backups; the
// archive codec still works, and settings hides the local backup storage UI.

import 'dart:typed_data';

const int kBackupKeepCount = 7;

bool get isBackupStorageSupported => false;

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

Future<BackupFileEntry> writeBackupFile({
  required String accountId,
  required String fileName,
  required Uint8List bytes,
  DateTime? savedAt,
}) async {
  throw UnsupportedError(
    'Local backup files are not available on this platform',
  );
}

Future<List<BackupFileEntry>> listBackupFiles({String? accountId}) async =>
    const [];

Future<Uint8List?> readBackupFile(String path) async => null;
