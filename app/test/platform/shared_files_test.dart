// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/platform/shared_files.dart';

void main() {
  test('clipboard images use the detected format even without a path', () {
    for (final (header, suffix) in [
      ('GIF89a'.codeUnits, 'gif'),
      ([0xff, 0xd8, 0xff], 'jpg'),
      ([0x49, 0x49, 0x2a, 0], 'tiff'),
      ([0x42, 0x4d, 0, 0], 'bmp'),
      ([0, 0, 0, 32, ...'ftypavif'.codeUnits], 'avif'),
      ([1, 2, 3], 'png'),
    ]) {
      expect(
        clipboardImageName(Uint8List.fromList(header)),
        'clipboard.$suffix',
      );
    }
  });
}
