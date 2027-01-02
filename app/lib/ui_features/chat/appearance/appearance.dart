// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// App-wide chat wallpaper. The old per-conversation format is read only
// until a global wallpaper is saved.

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/ui_features/chat/media/photo_transform.dart';

enum Wallpaper {
  /// The plain page colour.
  none,

  /// User-picked image stored encrypted on this device.
  custom,
}

enum WallpaperFilter { none, grayscale, warm, cool, theme }

/// A crop is relative to the original image, not the current window size.
class ChatAppearance {
  const ChatAppearance({
    this.wallpaper = Wallpaper.none,
    this.blur = 0,
    this.filter = WallpaperFilter.none,
    this.strength = .5,
    this.crop = fullImage,
    this.transform = const PhotoTransform(),
    this.imageSlot,
  });

  static const fullImage = Rect.fromLTWH(0, 0, 1, 1);
  static const maxBlur = 24.0;
  final Wallpaper wallpaper;
  final double blur;
  final WallpaperFilter filter;
  final double strength;
  final Rect crop;
  final PhotoTransform transform;
  final int? imageSlot;
  String? get imageKey => imageSlot == null ? null : '/wallpaper/$imageSlot';
  int get replacementSlot => imageSlot == 0 ? 1 : 0;

  String toPreference() => jsonEncode({
    'pattern': wallpaper.name,
    'blur': blur,
    'filter': filter.name,
    'strength': strength,
    'crop': [crop.left, crop.top, crop.right, crop.bottom],
    if (transform.turns != 0) 'turns': transform.turns,
    if (transform.angle != 0) 'angle': transform.angle,
    if (transform.mirrored) 'mirrored': true,
    'image': imageSlot,
  });

  static ChatAppearance fromPreference(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>) return const ChatAppearance();
      double bounded(String key, double fallback, double max) {
        final value = data[key];
        return value is num && value.isFinite
            ? value.clamp(0, max).toDouble()
            : fallback;
      }

      var crop = fullImage;
      if (data['crop'] case [num l, num t, num r, num b]
          when l >= 0 &&
              t >= 0 &&
              r <= 1 &&
              b <= 1 &&
              r - l >= 1 / kBackgroundMaxSide &&
              b - t >= 1 / kBackgroundMaxSide) {
        crop = Rect.fromLTRB(
          l.toDouble(),
          t.toDouble(),
          r.toDouble(),
          b.toDouble(),
        );
      }
      final slot = switch (data['image']) {
        0 => 0,
        1 => 1,
        _ => null,
      };
      final turns = data['turns'];
      final angle = data['angle'];
      return ChatAppearance(
        wallpaper: data['pattern'] == Wallpaper.custom.name && slot != null
            ? Wallpaper.custom
            : Wallpaper.none,
        crop: crop,
        transform: PhotoTransform(
          turns: turns is int && turns >= 0 && turns < 4 ? turns : 0,
          angle: angle is num && angle.abs() <= PhotoTransform.maxAngle
              ? angle.toDouble()
              : 0,
          mirrored: data['mirrored'] == true,
        ),
        imageSlot: slot,
        blur: bounded('blur', 0, maxBlur),
        filter:
            WallpaperFilter.values.asNameMap()[data['filter']] ??
            WallpaperFilter.none,
        strength: bounded('strength', .5, 1),
      );
    } on FormatException {
      return const ChatAppearance();
    }
  }

  /// Legacy rows store wallpaper and bubble indices. Only photos (index 6)
  /// still apply; built-in patterns now use the plain theme surface.
  static ChatAppearance decode(String? raw) {
    if (raw != null && raw.length >= 2 && raw[0] == '6') {
      return const ChatAppearance(wallpaper: Wallpaper.custom);
    }
    return const ChatAppearance();
  }
}
