// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/notifications/quiet_hours.dart';

void main() {
  test('same-day quiet range is inclusive at start, exclusive at end', () {
    const q = QuietHours(
      enabled: true,
      startMinutes: 9 * 60,
      endMinutes: 17 * 60,
    );
    expect(q.contains(DateTime(2026, 1, 1, 8, 59)), isFalse);
    expect(q.contains(DateTime(2026, 1, 1, 9, 0)), isTrue);
    expect(q.contains(DateTime(2026, 1, 1, 16, 59)), isTrue);
    expect(q.contains(DateTime(2026, 1, 1, 17, 0)), isFalse);
  });

  test('overnight quiet range wraps past midnight', () {
    const q = QuietHours(enabled: true);
    expect(q.contains(DateTime(2026, 1, 1, 23, 30)), isTrue);
    expect(q.contains(DateTime(2026, 1, 2, 0, 5)), isTrue);
    expect(q.contains(DateTime(2026, 1, 2, 6, 59)), isTrue);
    expect(q.contains(DateTime(2026, 1, 2, 7, 0)), isFalse);
    expect(q.contains(DateTime(2026, 1, 2, 12, 0)), isFalse);
  });

  test('disabled or empty range never suppresses', () {
    expect(
      const QuietHours(enabled: false).contains(DateTime(2026, 1, 2, 3)),
      isFalse,
    );
    expect(
      const QuietHours(
        enabled: true,
        startMinutes: 60,
        endMinutes: 60,
      ).contains(DateTime(2026, 1, 2, 1)),
      isFalse,
    );
  });
}
