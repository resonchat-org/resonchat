// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whether a chat message body is worth offering "Translate" for.

import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/language_profile.dart';

final _twoLetters = RegExp(r'\p{L}\P{L}*\p{L}', unicode: true);

// Languages without statistical data and secondary scripts of multilingual
// writing systems still take part in the conservative script check.
const _extraLanguagesByScript = {
  'Latin': 'gl no sr uz',
  'Cyrillic': 'ky uz',
  'Han': 'ja ko yue zh',
  'Bopomofo': 'zh',
  'Hiragana': 'ja',
  'Katakana': 'ja',
  'Hangul': 'ko',
  'Arabic': 'ps',
  'Hebrew': 'he yi',
  'Greek': 'el',
  'Devanagari': 'ne',
  'Bengali': 'as bn',
  'Gujarati': 'gu',
  'Gurmukhi': 'pa',
  'Kannada': 'kn',
  'Malayalam': 'ml',
  'Tamil': 'ta',
  'Telugu': 'te',
  'Thai': 'th',
  'Georgian': 'ka',
  'Armenian': 'hy',
};

final _localLetters = _indexLocalLetters();

Map<String, List<RegExp>> _indexLocalLetters() {
  final result = <String, List<RegExp>>{};
  for (final entry in [
    ...profileGroups.entries,
    ..._extraLanguagesByScript.entries,
  ]) {
    final letter = RegExp('(?=\\p{L})\\p{Script=${entry.key}}', unicode: true);
    for (final language in entry.value.split(' ')) {
      (result[language] ??= []).add(letter);
    }
  }
  return result;
}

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
/// Different scripts need no model. Within a local script, only a confident
/// match against the current UI profile can override the default veto.
bool isForeignText(
  String body,
  String uiLanguageCode, {
  LanguageProfile? profile,
}) {
  if (body.length < 2) return false;
  final prose = _noiseMarker.hasMatch(body)
      ? body.replaceAll(_nonProse, ' ')
      : body;
  if (!_twoLetters.hasMatch(prose)) return false;
  final language = languageTag(uiLanguageCode);
  final local = _localLetters[language];
  if (local == null) return false;
  if (!local.any((letter) => letter.hasMatch(prose))) return true;
  return profile != null &&
      profile.language == language &&
      profile.looksForeign(prose);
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
