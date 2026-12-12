// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/crypto/dual/negotiation.dart';
import 'package:test/test.dart';

void main() {
  test('auto mode uses only the capabilities of chat devices', () {
    for (final (devices, pq, classic, expected)
        in <(Set<int>, Set<int>, Set<int>, EncMode)>[
          ({}, {}, {}, EncMode.none),
          ({1}, {}, {1}, EncMode.standardOmemo),
          ({1}, {1}, {}, EncMode.pqOmemo),
          ({1, 2}, {1, 2}, {1, 2}, EncMode.pqOmemo),
          ({1, 2}, {1, 2}, {1}, EncMode.pqOmemo),
          ({1, 2}, {2}, {1, 2}, EncMode.standardOmemo),
          ({1, 2}, {1}, {1}, EncMode.none),
          ({1, 2, 3}, {1, 2}, {1, 2}, EncMode.none),
        ]) {
      for (final stale in [false, true]) {
        final result = decideEncMode(
          allDevices: devices,
          pqCapable: {...pq, if (stale) 99},
          omemoCapable: {...classic, if (stale) 99},
        );
        expect(
          result,
          expected,
          reason: 'devices=$devices pq=$pq classic=$classic stale=$stale',
        );
      }
    }
  });

  test('mode labels distinguish encrypted tracks from plaintext', () {
    expect(encModeLabel(EncMode.pqOmemo), 'OMEMO2');
    expect(encModeLabel(EncMode.standardOmemo), 'OMEMO');
    expect(encModeLabel(EncMode.none), 'Unencrypted');
  });
}
