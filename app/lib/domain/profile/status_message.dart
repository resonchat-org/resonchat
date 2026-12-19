// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// XEP-0054 vCard NOTE used as a profile status message (monocles
// "status messages"). Pure value layer so callers and tests agree on what
// is allowed to leave the device.

const int kMaxStatusMessageLength = 140;

/// Collapses whitespace to single spaces, strips control characters and
/// bounds the result to [kMaxStatusMessageLength] code points.
String sanitizeStatusMessage(String raw) {
  final buffer = StringBuffer();
  for (final rune in raw.runes) {
    if (rune == 0x09 || rune == 0x0A || rune == 0x0D || rune == 0x20) {
      buffer.writeCharCode(0x20);
    } else if (rune >= 0x20 && rune != 0x7F) {
      buffer.writeCharCode(rune);
    }
  }
  final collapsed = buffer.toString().replaceAll(RegExp(r' +'), ' ').trim();
  final runes = collapsed.runes.toList(growable: false);
  if (runes.length <= kMaxStatusMessageLength) return collapsed;
  return String.fromCharCodes(runes.take(kMaxStatusMessageLength)).trimRight();
}
