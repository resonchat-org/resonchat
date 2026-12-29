// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:unorm_dart/unorm_dart.dart' as unicode;

enum LockMethod {
  password,
  pin;

  // Only board input is case-insensitive. Never trim or fold passwords.
  String input(String value) =>
      this == pin ? value.toUpperCase() : unicode.nfc(value);

  bool accepts(String value) => switch (this) {
    pin => isValidAppLockPin(value),
    password => passwordIssue(value) == null,
  };
}

enum PasswordIssue { length, common }

/// Screen only new credentials. Future policy changes must never prevent
/// an existing user from decrypting their data.
PasswordIssue? passwordIssue(String value) {
  final normalized = LockMethod.password.input(value);
  final length = normalized.runes.length;
  if (length < 15 || length > 128) return PasswordIssue.length;
  final folded = normalized.trim().toLowerCase();
  if (folded.isEmpty ||
      _common.contains(folded) ||
      (folded + folded).indexOf(folded, 1) < folded.length ||
      _sequences.any((sequence) => sequence.contains(folded))) {
    return PasswordIssue.common;
  }
  return null;
}

// Whole-password checks stay offline, including application-specific guesses.
const _common = {
  'password1234567',
  'password12345678',
  'password123456789',
  'password1234567890',
  'passwordpassword',
  'passwordpassword1',
  'qwerty123456789',
  'qwerty1234567890',
  'qwertyuiop12345',
  'iloveyou1234567',
  'iloveyou12345678',
  'iloveyou123456789',
  'letmein123456789',
  'thisismypassword',
  'this is my password',
  'correct horse battery staple',
  'correcthorsebatterystaple',
  'resonchatpassword',
  'resonchat123456',
  'resonchat12345678',
  'resonchat123456789',
  'resonchat1234567890',
};

const _sequences = [
  '123456789012345678901234567890',
  '098765432109876543210987654321',
  'abcdefghijklmnopqrstuvwxyz',
  'zyxwvutsrqponmlkjihgfedcba',
  'qwertyuiopasdfghjklzxcvbnm',
  '1234567890qwertyuiopasdfghjklzxcvbnm',
];

/// Symbols for the 16 board cells, top-left → bottom-right (indices 0–15).
const kAppLockPinSymbols = '0123456789ABCDEF';

/// Whether [raw] is a valid stored PIN (4–16 of [kAppLockPinSymbols]).
bool isValidAppLockPin(String raw) {
  if (raw.length < 4 || raw.length > 16) return false;
  final upper = raw.toUpperCase();
  for (final c in upper.codeUnits) {
    if (!kAppLockPinSymbols.codeUnits.contains(c)) return false;
  }
  return true;
}
