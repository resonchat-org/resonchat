// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/media/file_extension.dart';

void main() {
  test('generated names normalize aliases and MIME parameters', () {
    expect(fileExtensionForMime(' IMAGE/JPG ; quality=80'), 'jpg');
    expect(fileExtensionForMime('image/gif', family: 'image'), 'gif');
    expect(fileExtensionForMime('image/tiff', family: 'image'), 'tiff');
    expect(fileExtensionForMime('video/quicktime'), 'mov');
    expect(fileExtensionForMime('audio/mp4'), 'm4a');
    expect(fileExtensionForMime('application/pdf', family: 'image'), isNull);
    expect(fileExtensionForMime('image/../../bad'), isNull);
    expect(fileExtensionForMime(null), isNull);
  });
}
