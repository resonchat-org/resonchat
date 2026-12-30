// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Notification quiet hours (monocles prefs): while enabled and the local
// clock is inside [start, end), shade notifications are suppressed. The
// range may wrap past midnight (22:00 → 07:00).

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
