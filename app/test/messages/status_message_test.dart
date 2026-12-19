// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/profile/status_message.dart';

void main() {
  test('status message collapses whitespace and strips control chars', () {
    expect(
      sanitizeStatusMessage('  busy\tworking\non  things  '),
      'busy working on things',
    );
    expect(sanitizeStatusMessage('hello\u0000\u0007world'), 'helloworld');
    expect(sanitizeStatusMessage('   '), '');
  });

  test(
    'status message is bounded to 140 code points without splitting emoji',
    () {
      final long = '😀' * 200;
      final clean = sanitizeStatusMessage(long);
      expect(clean.runes.length, kMaxStatusMessageLength);
      expect(clean.runes.every((r) => r == 0x1F600), isTrue);
      expect(sanitizeStatusMessage('ok'), 'ok');
    },
  );
}
