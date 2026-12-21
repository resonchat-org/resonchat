// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Notification quiet hours (monocles prefs): while enabled and the local
// clock is inside [start, end), shade notifications are suppressed. The
// range may wrap past midnight (22:00 → 07:00).

import 'package:resonchat/persistence/prefs_database.dart';

const int kDefaultQuietStartMinutes = 22 * 60;
const int kDefaultQuietEndMinutes = 7 * 60;

class QuietHours {
  const QuietHours({
    this.enabled = false,
    this.startMinutes = kDefaultQuietStartMinutes,
    this.endMinutes = kDefaultQuietEndMinutes,
  });

  final bool enabled;
  final int startMinutes;
  final int endMinutes;

  bool contains(DateTime local) {
    if (!enabled) return false;
    if (startMinutes == endMinutes) return false;
    final time = local.toLocal();
    final m = time.hour * 60 + time.minute;
    if (startMinutes < endMinutes) {
      return m >= startMinutes && m < endMinutes;
    }
    return m >= startMinutes || m < endMinutes;
  }

  QuietHours copyWith({bool? enabled, int? startMinutes, int? endMinutes}) =>
      QuietHours(
        enabled: enabled ?? this.enabled,
        startMinutes: startMinutes ?? this.startMinutes,
        endMinutes: endMinutes ?? this.endMinutes,
      );

  @override
  bool operator ==(Object other) =>
      other is QuietHours &&
      other.enabled == enabled &&
      other.startMinutes == startMinutes &&
      other.endMinutes == endMinutes;

  @override
  int get hashCode => Object.hash(enabled, startMinutes, endMinutes);
}

Future<QuietHours> loadQuietHours([PrefsDatabase? prefs]) async {
  try {
    final db = prefs ?? appPrefs;
    return await db.transaction(() async {
      final enabled = await db.getString('pref_quiet_hours_enabled') == '1';
      final start = int.tryParse(
        await db.getString('pref_quiet_hours_start') ?? '',
      );
      final end = int.tryParse(
        await db.getString('pref_quiet_hours_end') ?? '',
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

Future<void> saveQuietHours(QuietHours value, {PrefsDatabase? prefs}) async {
  final db = prefs ?? appPrefs;
  await db.transaction(() async {
    await db.setString('pref_quiet_hours_enabled', value.enabled ? '1' : '0');
    await db.setString('pref_quiet_hours_start', '${value.startMinutes}');
    await db.setString('pref_quiet_hours_end', '${value.endMinutes}');
  });
}

Future<bool> isQuietHoursActive([DateTime? now]) async =>
    (await loadQuietHours()).contains(now ?? DateTime.now());
