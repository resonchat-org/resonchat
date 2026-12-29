// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/locale_controller.dart';

Map<String, dynamic> _catalog(String language) =>
    jsonDecode(File('lib/l10n/lang/$language.arb').readAsStringSync());

void main() {
  test('each locale supplies the template messages and their arguments', () {
    final template = _catalog('en');
    final keys = template.keys.where((key) => !key.startsWith('@')).toSet();
    for (final locale in AppLocalizations.supportedLocales) {
      final catalog = _catalog(locale.languageCode);
      expect(catalog.keys.where((k) => !k.startsWith('@')).toSet(), keys);
      for (final key in catalog.keys.where(
        (k) => k.startsWith('@') && !k.startsWith('@@'),
      )) {
        expect(
          keys,
          contains(key.substring(1)),
          reason: 'Orphan metadata $key',
        );
      }
      for (final key in keys) {
        final text = catalog[key] as String;
        final args = template['@$key']?['placeholders'] as Map?;
        expect(text.trim(), isNotEmpty, reason: '$locale.$key');
        for (final name in args?.keys ?? const []) {
          expect(text, contains('{$name'), reason: '$locale.$key');
        }
      }
    }
  });

  test('setting descriptions use sentence punctuation in every locale', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final end = locale.languageCode == 'zh' ? '。' : '.';
      for (final entry in _catalog(locale.languageCode).entries) {
        final key = entry.key;
        // The sticker pack summary is an input label.
        if (key.startsWith('@') || key == 'stickerPackSummary') continue;
        if (key.endsWith('Summary') ||
            const {
              'shareAppInfoHint',
              'shareOsInfoHint',
              'shareTimeZoneHint',
              'sharePresenceHint',
              'callPrivacy',
              'callRelayHint',
              'cacheLimitHint',
              'stickersAsImagesHint',
              'socks5ProxyPortHint',
              'socks5ProxyHostHint',
              'migrationIdentityNote',
              'scheduleHint',
              'scheduleMonthlyHint',
              'scheduleIndependent',
              'autoReplyLengthLimit',
            }.contains(key)) {
          expect(entry.value, endsWith(end), reason: '$locale.$key');
        }
      }
    }
  });

  test('localized counts respect each language and the singular form', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(en.durationMinutes(1), '1 minute');
    expect(en.durationMinutes(5), '5 minutes');
    expect(en.autoReplyRuleCount(1), '1 rule');
    expect(en.autoReplyRuleCount(0), '0 rules');
    expect(en.migrationExportDone(1, 1), 'Saved 1 of 1 migration file.');
    expect(zh.durationMonths(3), '3 个月');
    expect(zh.autoReplyRuleCount(1), '1 条规则');
  });

  test(
    'stored language tags and device locales resolve to supported languages',
    () {
      expect(localeFromPref('zh_CN'), const Locale('zh'));
      expect(localeFromPref('zh-CN'), const Locale('zh'));
      expect(localeFromPref(''), isNull);
      expect(localeFromPref('unknown'), isNull);
      expect(resolveAppLocale(const Locale('zh', 'SG')), const Locale('zh'));
      expect(resolveAppLocale(const Locale('fr')), const Locale('en'));
    },
  );
}
