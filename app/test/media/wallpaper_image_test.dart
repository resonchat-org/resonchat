// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/persistence/constants.dart';

void main() {
  test(
    'refuses empty, undecodable and oversized input before saving',
    () async {
      await expectLater(
        WallpaperImage.read(const Stream.empty()),
        throwsFormatException,
      );
      await expectLater(
        WallpaperImage.read(Stream.value(Uint8List(20))),
        throwsA(anything),
      );
      final chunk = Uint8List(1024 * 1024);
      final input = Stream.fromIterable(
        List.filled(kBackgroundMaxBytes ~/ chunk.length + 1, chunk),
      );
      await expectLater(WallpaperImage.read(input), throwsFormatException);
    },
  );

  test('does not accept an animated wallpaper', () async {
    final image = img.Image(width: 40, height: 20)..addFrame();
    await expectLater(
      WallpaperImage.read(Stream.value(img.encodeGif(image))),
      throwsFormatException,
    );
  });
}
