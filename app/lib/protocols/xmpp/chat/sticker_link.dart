// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// File name used when uploading an image for the first time.
String stickerUploadName(int id, String mime) {
  final ext = switch (mime.toLowerCase()) {
    'image/jpeg' || 'image/jpg' => 'jpg',
    'image/gif' => 'gif',
    'image/webp' => 'webp',
    _ => 'png',
  };
  return 'sticker-$id.$ext';
}
