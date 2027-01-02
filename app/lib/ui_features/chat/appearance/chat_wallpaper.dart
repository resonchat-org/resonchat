// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/appearance/wallpaper_preferences.dart';

/// Only an active custom wallpaper needs a decoded image.
class ChatWallpaper extends ConsumerWidget {
  const ChatWallpaper({
    super.key,
    required this.chat,
    required this.base,
    required this.accent,
  });

  final ChatRef chat;
  final Color base;
  final Color accent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final global = ref.watch(globalWallpaperProvider);
    // Only a successful read of an absent setting enables legacy fallback.
    // Never flash an old conversation image during startup or on read errors.
    final legacy = global is AsyncData<ChatAppearance?> && global.value == null;
    final appearance = legacy
        ? ChatAppearance.decode(
            ref.watch(chatProvider(chat.key)).value?.appearance,
          )
        : global.value ?? const ChatAppearance();
    final bytes = appearance.wallpaper == Wallpaper.custom
        ? ref
              .watch(
                wallpaperBytesProvider(
                  appearance.imageKey ?? chat.conversationId,
                ),
              )
              .value
        : null;
    return WallpaperSurface(
      appearance: appearance,
      bytes: bytes,
      base: base,
      accent: accent,
    );
  }
}

/// The settings preview and transcript render the same non-destructive edits.
/// The message list is a sibling, never a child of either filter.
class WallpaperSurface extends StatelessWidget {
  const WallpaperSurface({
    super.key,
    required this.appearance,
    required this.bytes,
    required this.base,
    required this.accent,
  });

  final ChatAppearance appearance;
  final Uint8List? bytes;
  final Color base;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final image = bytes;
    if (appearance.wallpaper != Wallpaper.custom || image == null) {
      return ColoredBox(color: base);
    }
    Widget result = _cropped(image, appearance.crop);
    final filter = _colorFilter();
    if (filter != null) {
      result = ColorFiltered(colorFilter: filter, child: result);
    }
    final sigma = appearance.blur;
    if (sigma > 0) {
      result = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: ui.TileMode.clamp,
        ),
        child: result,
      );
    }
    return RepaintBoundary(
      child: ClipRect(
        child: ColoredBox(color: base, child: result),
      ),
    );
  }

  // FittedBox first measures the bounded image at its natural size. Align
  // exposes the selected fraction, which then covers any screen aspect ratio.
  Widget _cropped(Uint8List original, Rect rect) {
    final photo = wallpaperPhoto(original);
    double offset(double start, double extent) =>
        extent >= 1 ? 0 : 2 * start / (1 - extent) - 1;
    return FittedBox(
      fit: BoxFit.cover,
      child: ClipRect(
        child: Align(
          alignment: Alignment(
            offset(rect.left, rect.width),
            offset(rect.top, rect.height),
          ),
          widthFactor: rect.width,
          heightFactor: rect.height,
          child: Image(
            image: photo,
            frameBuilder: appearance.transform.isIdentity
                ? null
                : (_, child, _, _) {
                    final size = photo.sourceSize;
                    return size == null
                        ? child
                        : appearance.transform.apply(child, size, rect);
                  },
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }

  ColorFilter? _colorFilter() {
    final amount = appearance.strength;
    final filter = appearance.filter;
    if (amount == 0 || filter == WallpaperFilter.none) return null;
    if (filter == WallpaperFilter.theme) {
      return ColorFilter.mode(
        accent.withValues(alpha: amount),
        BlendMode.srcATop,
      );
    }
    if (filter == WallpaperFilter.grayscale) {
      final r = .2126 * amount, g = .7152 * amount, b = .0722 * amount;
      final keep = 1 - amount;
      return ColorFilter.matrix([
        keep + r,
        g,
        b,
        0,
        0,
        r,
        keep + g,
        b,
        0,
        0,
        r,
        g,
        keep + b,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ]);
    }
    final shift = (filter == WallpaperFilter.warm ? 1 : -1) * amount * 42;
    return ColorFilter.matrix([
      1,
      0,
      0,
      0,
      shift,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
      -shift,
      0,
      0,
      0,
      1,
      0,
    ]);
  }
}
