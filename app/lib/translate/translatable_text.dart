// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whether a chat message body is worth offering "Translate" for.

final _letterOrNumber = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Manual translation also supports a single letter or a number.
bool isTranslatableText(String body) => _letterOrNumber.hasMatch(body);

/// Whether the message-action menu should offer Translate.
///
/// Hides for empty / emoji-only bodies, undecrypted or retracted rows, and
/// media/file messages (`mediaUrl` / local attachment).
bool canOfferTranslate({
  required String body,
  required bool decrypted,
  required bool retracted,
  required bool hasMedia,
}) {
  if (retracted || !decrypted || hasMedia) return false;
  return isTranslatableText(body);
}
