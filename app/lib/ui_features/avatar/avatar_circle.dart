// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// Shared photo rendering. Invalid or missing images use the same placeholder.
class AvatarCircle extends StatelessWidget {
  const AvatarCircle({
    super.key,
    required this.bytes,
    required this.radius,
    required this.fallback,
  });
  final Uint8List? bytes;
  final double radius;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final data = bytes;
    if (data == null || data.isEmpty) return fallback;
    return ClipOval(
      child: Image.memory(
        data,
        width: radius * 2,
        height: radius * 2,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
