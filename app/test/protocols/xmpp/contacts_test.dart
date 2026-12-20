// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/protocols/xmpp/contacts.dart';

void main() {
  group('bare JID normalisation', () {
    test('keeps a bare JID as-is', () {
      expect(bareJidOf('user@example.org'), 'user@example.org');
    });

    test('drops the resource, since the roster is per account', () {
      expect(bareJidOf('user@example.org/phone'), 'user@example.org');
      expect(bareJidOf('user@example.org/Some.Resource'), 'user@example.org');
    });

    test('trims surrounding whitespace', () {
      expect(bareJidOf('  user@example.org  '), 'user@example.org');
    });

    test('rejects anything that is not a JID', () {
      for (final bad in [
        '',
        'notajid',
        '@example.org',
        'user@',
        'user@@example.org',
        'a@b@c',
      ]) {
        expect(bareJidOf(bad), isNull, reason: 'accepted "$bad"');
      }
    });
  });
}
