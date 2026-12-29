// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/ui_features/chat/composer/chat_composer.dart';

void main() {
  late ChatComposer input;
  setUp(() {
    input = ChatComposer();
    addTearDown(input.dispose);
  });

  test('sending a location preserves draft text and selection', () {
    input.text = 'still typing';
    input.selection = const TextSelection.collapsed(offset: 5);
    final before = input.value;
    const point = GeoPoint(latitude: 31, longitude: 121);
    expect(input.takeMessage(location: point), (
      body: point.toGeoUri(),
      draft: null,
    ));
    expect(input.value, before);
    expect(input.takeMessage(), (body: before.text, draft: before.text));
    expect(input.takeMessage(), isNull);
  });

  test('emoji and pasted text replace a reversed selection or append without focus', () {
    input.text = 'one two';
    input.insert('!');
    expect(input.text, 'one two!');
    input.selection = const TextSelection(baseOffset: 7, extentOffset: 4);
    input.insert('🙂');
    expect(input.text, 'one 🙂!');
    expect(input.selection, const TextSelection.collapsed(offset: 6));
  });
}
