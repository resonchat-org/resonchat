// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/translate/translatable_text.dart';

void main() {
  group('isForeignText', () {
    test('recognizes foreign scripts by the primary UI language', () {
      expect(isForeignText('Hi!', ' zh-Hans '), isTrue);
      expect(isForeignText('你好', 'EN_US'), isTrue);
      for (final body in ['Привет', 'مرحبا', '안녕하세요', 'かな', 'नमस्ते']) {
        expect(isForeignText(body, 'zh'), isTrue, reason: body);
        expect(isForeignText(body, 'en'), isTrue, reason: body);
      }
    });

    test('uses the UI writing system, including multi-script languages', () {
      for (final (ui, local, foreign) in [
        ('fr-FR', 'Ça va ?', 'Привет'),
        ('de', 'Guten Tag', '你好'),
        ('ru_RU', 'Привет', 'Hello'),
        ('ar', 'مرحبا', 'こんにちは'),
        ('hi', 'नमस्ते', 'Hello'),
        ('ja', 'かなカナ', 'Привет'),
        ('ja', '東京', 'Hello'),
        ('ko', '안녕하세요', 'Bonjour'),
      ]) {
        expect(isForeignText(local, ui), isFalse, reason: ui);
        expect(isForeignText(foreign, ui), isTrue, reason: ui);
      }
    });

    test('a single local letter vetoes even a long foreign passage', () {
      for (final body in ['中文', 'hello中', 'わかりますか私', 'Hi 𠮷']) {
        expect(isForeignText(body, 'zh'), isFalse, reason: body);
      }
      for (final body in ['Hello', 'français', '東京 A', 'Привет é', '你好 Ｚ']) {
        expect(isForeignText(body, 'en'), isFalse, reason: body);
      }
    });

    test('does not guess when the UI language is unknown', () {
      for (final ui in ['', 'auto', 'und', 'xx']) {
        expect(isForeignText('Привет', ui), isFalse, reason: ui);
      }
    });

    test('counts Unicode letters, not digits, marks or UTF-16 units', () {
      for (final body in [
        '',
        ' \n ',
        '😀👍!?',
        '7',
        '123456',
        '−12,345.67%',
        '٠١٢٣٤٥',
        '1️⃣ 2️⃣',
        '１２٣Ⅳ',
        'e\u0301!',
        '𠮷',
        '\uD800A',
      ]) {
        expect(isForeignText(body, 'zh'), isFalse, reason: body);
        expect(isForeignText(body, 'en'), isFalse, reason: body);
      }
      expect(isForeignText('𠮷𠮷', 'en'), isTrue);
      expect(isForeignText('a 😀 7 b', 'zh'), isTrue);
    });

    test('ignores links, account identifiers, mentions and code', () {
      for (final body in [
        'HTTPS://example.org/a?q=Hello#fragment',
        'https://[::1]/path_(more)?items=one,two',
        'www.example.net example.org/path',
        'mailto:me@example.org alice+work@example.org',
        'xmpp:room@example.org?join bob@server/phone',
        '@alice:example.org @bob ＠carol #chat:example.org',
        'matrix:u/alice:example.org',
        '`final name = value;`',
        '```dart\nprint(`example`);\n```',
        '~~~js\nconst a = 0;',
        'A @alice https://example.org `code`',
      ]) {
        expect(isForeignText(body, 'zh'), isFalse, reason: body);
      }
      expect(isForeignText('`你好` @小明', 'en'), isFalse);
    });

    test('only the remaining prose contributes to script and length', () {
      expect(isForeignText('Hi @小明 `中文`', 'zh'), isTrue);
      expect(isForeignText('@bob,你好', 'en'), isTrue);
      expect(isForeignText('@alice:example.org，早安', 'en'), isTrue);
      expect(isForeignText('https://example.org，早安', 'en'), isTrue);
      expect(isForeignText('```dart\nprint(1);\n```\n你好', 'en'), isTrue);
      expect(isForeignText('你 @alice `hello`', 'en'), isFalse);
    });
  });

  test('manual translation still allows short, numeric and code bodies', () {
    for (final body in ['A', '123', '`code`', 'https://example.org']) {
      expect(
        canOfferTranslate(
          body: body,
          decrypted: true,
          retracted: false,
          hasMedia: false,
        ),
        isTrue,
        reason: body,
      );
    }
  });

  test('isTranslatableText skips empty and emoji-only', () {
    expect(isTranslatableText(''), isFalse);
    expect(isTranslatableText('   '), isFalse);
    expect(isTranslatableText('😀👍'), isFalse);
    expect(isTranslatableText('Hello'), isTrue);
    expect(isTranslatableText('你好'), isTrue);
    expect(isTranslatableText('ok 😀'), isTrue);
  });

  test('canOfferTranslate skips media and undecrypted', () {
    expect(
      canOfferTranslate(
        body: 'Hello',
        decrypted: true,
        retracted: false,
        hasMedia: false,
      ),
      isTrue,
    );
    expect(
      canOfferTranslate(
        body: 'Hello',
        decrypted: true,
        retracted: false,
        hasMedia: true,
      ),
      isFalse,
    );
    expect(
      canOfferTranslate(
        body: 'Hello',
        decrypted: false,
        retracted: false,
        hasMedia: false,
      ),
      isFalse,
    );
  });
}
