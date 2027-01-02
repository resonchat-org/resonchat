// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/translate/translatable_text.dart';

void main() {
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
    expect(isTranslatableText('𠮷'), isTrue);
    expect(isTranslatableText('１２３'), isTrue);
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
