// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whether a chat message body is worth offering "Translate" for.

import 'package:resonchat/translate/chat_auto_translate.dart';

final _hanLetter = RegExp(r'(?=\p{L})\p{Script=Han}', unicode: true);
final _latinLetter = RegExp(r'(?=\p{L})\p{Script=Latin}', unicode: true);
final _twoLetters = RegExp(r'\p{L}\P{L}*\p{L}', unicode: true);

final _noiseMarker = RegExp(r'[.`~:@＠]');
const _localPart = r'[\p{L}\p{M}\p{N}._%+-]';
final _nonProse = RegExp(
  // An unfinished fence runs to the end; inline code stops at a line break.
  r'```.*?(?:```|$)|~~~.*?(?:~~~|$)|``?[^`\r\n]*`{0,2}'
  // Start unbounded words at a token boundary to avoid retrying a long
  // word from every character when there is no @, scheme or domain.
  r'|(?:[!#][\w.-]+:'
  '|(?<!$_localPart)$_localPart*[@＠])'
  r'''[^\s<>"'`()\[\]{},，。！？、；：]+'''
  // Unlike mentions and JIDs, links can contain brackets and commas.
  r'|(?:(?<![\w+.-])[a-z][\w+.-]*://|www\.|(?:mailto|xmpp|matrix|geo|tel):'
  r'|(?<![\w.-])(?:[\w-]+\.)+[a-z]{2,}\b'
  r''')[^\s<>"'`，。！？、；：]*''',
  unicode: true,
  caseSensitive: false,
  dotAll: true,
);

/// Whether an unquoted [body] is a candidate for automatic translation.
///
/// This is a script heuristic, not language detection. Any letter in the
/// UI script vetoes the whole message, including mixed-script prose.
bool isForeignText(String body, String uiLanguageCode) {
  if (body.length < 2) return false;
  final localLetter = switch (languageTag(uiLanguageCode)) {
    'zh' => _hanLetter,
    'en' => _latinLetter,
    _ => null,
  };
  if (localLetter == null) return false;
  final prose = _noiseMarker.hasMatch(body)
      ? body.replaceAll(_nonProse, ' ')
      : body;
  return !localLetter.hasMatch(prose) && _twoLetters.hasMatch(prose);
}

/// True when [body] has letters or digits (not empty / whitespace / emoji-only).
bool isTranslatableText(String body) {
  final t = body.trim();
  if (t.isEmpty) return false;
  for (final rune in t.runes) {
    final ch = String.fromCharCode(rune);
    // Letters (any script) or ASCII digits — skip pure emoji / punctuation.
    if (RegExp(r'\p{L}', unicode: true).hasMatch(ch) ||
        RegExp(r'\p{N}', unicode: true).hasMatch(ch)) {
      return true;
    }
  }
  return false;
}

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
