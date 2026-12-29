// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/security/lock_method.dart';

void main() {
  test('password length counts normalized Unicode code points', () {
    expect(passwordIssue('orchard wind 🌙'), PasswordIssue.length);
    expect(passwordIssue('orchard wind 🌙🌱'), isNull);
    expect(passwordIssue('orchard wind e\u0301'), PasswordIssue.length);
    expect(passwordIssue('${"海" * 127}天'), isNull);
    expect(passwordIssue('${"海" * 128}天'), PasswordIssue.length);
  });
  test(
    'passphrases need no forced mix and screening checks the whole value',
    () {
      expect(passwordIssue('silver forests beyond the stream'), isNull);
      expect(passwordIssue('passwordpassword'), PasswordIssue.common);
      expect(passwordIssue('123456789012345'), PasswordIssue.common);
      expect(passwordIssue(' ' * 16), PasswordIssue.common);
      expect(passwordIssue('A' * 30), PasswordIssue.common);
      expect(passwordIssue('resonchat123456'), PasswordIssue.common);
      expect(passwordIssue('silver passwordpassword orchard'), isNull);
    },
  );
}
