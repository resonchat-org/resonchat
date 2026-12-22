// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_features/chat/thread_identicon.dart';

void main() {
  group('identicon', () {
    test('hash is stable', () {
      expect(
        threadIdenticonHashSync('same-id'),
        threadIdenticonHashSync('same-id'),
      );
      expect(threadIdenticonHashSync('a'), isNot(threadIdenticonHashSync('b')));
    });
  });
}
