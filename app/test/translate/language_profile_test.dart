// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/translate/language_profile.dart';
import 'package:resonchat/translate/translatable_text.dart';

Future<LanguageProfile> _load(String language) async {
  final data = await rootBundle.load('assets/language_profiles/$language.bin');
  return LanguageProfile(language, data);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all 50 profiles have 256 distinct sorted pairs in 1 KiB', () async {
    expect(profileScripts, hasLength(50));
    for (final code in profileScripts.keys) {
      final data = await rootBundle.load('assets/language_profiles/$code.bin');
      expect(data.lengthInBytes, 1024, reason: code);
      var previous = 0;
      for (var i = 0; i < data.lengthInBytes; i += 4) {
        final pair = data.getUint32(i) >>> 8;
        expect(pair, greaterThan(previous), reason: code);
        previous = pair;
      }
    }
  });

  test('rejects incomplete data before scoring', () {
    expect(() => LanguageProfile('en', ByteData(20)), throwsFormatException);
  });

  test(
    'distinguishes languages sharing a script on sufficient evidence',
    () async {
      for (final (code, local, foreign) in [
        (
          'en',
          'Can you send me the address again?',
          'Gracias por tu ayuda, hasta mañana.',
        ),
        (
          'fr',
          'Merci pour ton aide et à demain !',
          'Good morning, how are you today?',
        ),
        (
          'ru',
          'Спасибо за помощь, до завтра!',
          'Можеш надіслати мені адресу ще раз?',
        ),
        (
          'ar',
          'هل يمكنك إرسال العنوان مرة أخرى؟',
          'میشه دوباره آدرس را برای من بفرستی؟',
        ),
        (
          'mr',
          'तुम्ही मला पुन्हा पत्ता पाठवू शकता का',
          'क्या आप मुझे पता फिर से भेज सकते हैं',
        ),
      ]) {
        final profile = await _load(code);
        expect(
          isForeignText(local, code, profile: profile),
          isFalse,
          reason: code,
        );
        expect(
          isForeignText(foreign, code, profile: profile),
          isTrue,
          reason: code,
        );
      }
    },
  );

  test(
    'missing, stale and ambiguous profiles cannot trigger a request',
    () async {
      final english = await _load('en');
      const spanish = 'Gracias por tu ayuda, hasta mañana.';
      expect(isForeignText(spanish, 'en'), isFalse);
      expect(isForeignText(spanish, 'es', profile: english), isFalse);
      expect(isForeignText(spanish, 'en-US', profile: english), isTrue);
      expect(isForeignText('早上好', 'en', profile: english), isTrue);
      for (final body in [
        '123 ٤٥٦ ７８９ 1234567890',
        'Bonjour !',
        'no no no no no no',
        'haha haha haha haha',
        '12345 OK 56789',
        'Hello `$spanish`',
        '日本語 $spanish',
        '${'x' * 600} $spanish',
        '$spanish ${'x' * 600} 日本語',
        'https://example.org/path/words @someone',
      ]) {
        expect(
          isForeignText(body, 'en', profile: english),
          isFalse,
          reason: body,
        );
      }
    },
  );
}
