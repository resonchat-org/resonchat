// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/widgets/adaptive_image.dart';

/// Clip the complete avatar once, including any member photos in a room mosaic.
class AvatarCircle extends StatelessWidget {
  const AvatarCircle({
    super.key,
    this.bytes,
    required this.radius,
    required this.fallback,
  });
  final Uint8List? bytes;
  final double radius;
  final Widget fallback;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: radius * 2,
    child: ClipOval(
      child: AvatarPhoto(bytes: bytes, fallback: fallback),
    ),
  );
}

/// Fills either a whole circle or a single rectangular tile.
class AvatarPhoto extends StatelessWidget {
  const AvatarPhoto({super.key, required this.bytes, required this.fallback});

  final Uint8List? bytes;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final data = bytes;
    if (data == null || data.isEmpty) return fallback;
    return AdaptiveImage(
      data,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

class GroupAvatarPlaceholder extends StatelessWidget {
  const GroupAvatarPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.secondaryContainer,
      child: FractionallySizedBox(
        widthFactor: .64,
        heightFactor: .64,
        child: FittedBox(
          child: Icon(Icons.group_rounded, color: colors.onSecondaryContainer),
        ),
      ),
    );
  }
}
