// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/media/file_extension.dart';

/// File name used when uploading an image for the first time.
String stickerUploadName(int id, String mime) {
  final ext = fileExtensionForMime(mime, family: 'image') ?? 'png';
  return 'sticker-$id.$ext';
}
