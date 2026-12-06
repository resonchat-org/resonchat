// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Track-selection state machine (docs/02 §6).

import 'package:test/test.dart';

import 'package:resonchat/crypto/dual/negotiation.dart';

void main() {
  group('decideEncMode', () {
    test('empty recipient set cannot encrypt', () {
      expect(
        decideEncMode(allDevices: {}, pqCapable: {}, omemoCapable: {}),
        EncMode.none,
      );
    });

    test('all devices PQ-capable picks the B track', () {
      expect(
        decideEncMode(
          allDevices: {1, 2},
          pqCapable: {1, 2},
          omemoCapable: {1, 2},
        ),
        EncMode.pqOmemo,
      );
    });

    test('mixed devices fall back to standard OMEMO', () {
      expect(
        decideEncMode(allDevices: {1, 2}, pqCapable: {1}, omemoCapable: {1, 2}),
        EncMode.standardOmemo,
      );
    });

    test('a device with no bundle at all blocks encryption', () {
      expect(
        decideEncMode(
          allDevices: {1, 2, 3},
          pqCapable: {1, 2},
          omemoCapable: {1, 2},
        ),
        EncMode.none,
      );
    });

    test('capability sets must not include devices outside the chat', () {
      expect(
        decideEncMode(allDevices: {1}, pqCapable: {1, 9}, omemoCapable: {1}),
        EncMode.pqOmemo,
      );
      expect(
        decideEncMode(allDevices: {1}, pqCapable: {9}, omemoCapable: {1}),
        EncMode.standardOmemo,
      );
    });

    test('a device on neither track blocks encryption', () {
      expect(
        decideEncMode(allDevices: {1, 2}, pqCapable: {1}, omemoCapable: {1}),
        EncMode.none,
      );
    });

    test('PQ-only devices (no classic bundle) still pick the B track', () {
      // monocles can keep a live OMEMO2 bundle for an id whose axolotl
      // bundle no longer verifies — that device is reachable on B alone.
      expect(
        decideEncMode(allDevices: {5}, pqCapable: {5}, omemoCapable: {}),
        EncMode.pqOmemo,
      );
      expect(
        decideEncMode(allDevices: {1, 5}, pqCapable: {1, 5}, omemoCapable: {1}),
        EncMode.pqOmemo,
      );
    });
  });
}
