// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart'
    show Colors, TextPainter, TextSpan, TextStyle;

import 'package:resonchat/media/avatar_initial.dart';
import 'package:resonchat/persistence/constants.dart';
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
    Uint8List? thumbnail,
    String title, {
    String? address,
  }) async {
    final png = thumbnail != null && thumbnail.isNotEmpty
        ? thumbnail
        : address == null
        ? null
        : await _initial(title, address);
    if (png == null) return null;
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

  // A notification can arrive before the inbox has loaded the photo. Never
  // start a network request or cache a placeholder as the real thumbnail.
  static Future<Uint8List?> _initial(String title, String address) async {
    const side = avatarThumbnailSide;
    const radius = side / 2;
    final colour = tintFor(address, Colors.blue);
    final letter = TextPainter(
      text: TextSpan(
        text: avatarInitial(title, address),
        style: TextStyle(
          color: colour,
          fontSize: radius * .8,
          fontWeight: ui.FontWeight.w500,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawCircle(
      const ui.Offset(radius, radius),
      radius,
      ui.Paint()..color = avatarFill(colour),
    );
    letter.paint(
      canvas,
      ui.Offset(radius - letter.width / 2, radius - letter.height / 2),
    );
    letter.dispose();
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(side, side);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes == null ? null : Uint8List.sublistView(bytes);
    } finally {
      image?.dispose();
      picture.dispose();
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
