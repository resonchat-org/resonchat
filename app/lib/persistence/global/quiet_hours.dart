// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/notifications/quiet_hours.dart';
import 'package:resonchat/persistence/global/global_database.dart';

Future<QuietHours> loadQuietHours([GlobalDatabase? prefs]) async {
  try {
    final db = prefs ?? globalDatabase;
    return await db.transaction(() async {
      final enabled =
          await db.preferencesDao.getString('pref_quiet_hours_enabled') == '1';
      final start = int.tryParse(
        await db.preferencesDao.getString('pref_quiet_hours_start') ?? '',
      );
      final end = int.tryParse(
        await db.preferencesDao.getString('pref_quiet_hours_end') ?? '',
      );
      return QuietHours(
        enabled: enabled,
        startMinutes: (start != null && start >= 0 && start < 24 * 60)
            ? start
            : kDefaultQuietStartMinutes,
        endMinutes: (end != null && end >= 0 && end < 24 * 60)
            ? end
            : kDefaultQuietEndMinutes,
      );
    });
  } catch (_) {
    return const QuietHours();
  }
}

Future<void> saveQuietHours(QuietHours value, {GlobalDatabase? prefs}) async {
  final db = prefs ?? globalDatabase;
  await db.transaction(() async {
    await db.preferencesDao.setString(
      'pref_quiet_hours_enabled',
      value.enabled ? '1' : '0',
    );
    await db.preferencesDao.setString(
      'pref_quiet_hours_start',
      '${value.startMinutes}',
    );
    await db.preferencesDao.setString(
      'pref_quiet_hours_end',
      '${value.endMinutes}',
    );
  });
}

Future<bool> isQuietHoursActive([DateTime? now]) async =>
    (await loadQuietHours()).contains(now ?? DateTime.now());
