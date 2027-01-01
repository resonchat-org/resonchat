// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'package:resonchat/persistence/media_store.dart';

/// Prepare only the image representation the current notification host reads.
final class NotificationAvatar {
  const NotificationAvatar._({
    this.android,
    this.linux,
    this.darwin,
    this.windows,
    this.web,
  });

  final ByteArrayAndroidBitmap? android;
  final ByteDataLinuxIcon? linux;
  final DarwinNotificationAttachment? darwin;
  final WindowsImage? windows;
  final Uri? web;

  static Future<NotificationAvatar?> prepare(
    Uint8List png,
    String title,
  ) async {
    if (png.isEmpty) return null;
    if (kIsWeb) {
      return NotificationAvatar._(web: await mediaStore.previewPng(png));
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return NotificationAvatar._(android: ByteArrayAndroidBitmap(png));
      case TargetPlatform.linux:
        return NotificationAvatar._(linux: await _linuxIcon(png));
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        final uri = await mediaStore.previewPng(png);
        return NotificationAvatar._(
          darwin: DarwinNotificationAttachment(
            uri.toFilePath(),
            hideThumbnail: false,
          ),
        );
      case TargetPlatform.windows:
        return NotificationAvatar._(
          windows: WindowsImage(
            await mediaStore.previewPng(png),
            altText: title,
            placement: WindowsImagePlacement.appLogoOverride,
            crop: WindowsImageCrop.circle,
          ),
        );
      case TargetPlatform.fuchsia:
        return null;
    }
  }

  // The freedesktop image-data hint takes decoded pixels, not encoded PNG.
  static Future<ByteDataLinuxIcon> _linuxIcon(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    ui.Image? image;
    try {
      image = (await codec.getNextFrame()).image;
      final pixels = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      return ByteDataLinuxIcon(
        LinuxRawIconData(
          data: Uint8List.sublistView(pixels!),
          width: image.width,
          height: image.height,
          channels: 4,
          hasAlpha: true,
        ),
      );
    } finally {
      image?.dispose();
      codec.dispose();
    }
  }
}
