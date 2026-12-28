// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

const mobileExpandedWidth = 840.0;

/// Navigation and workspace layout for the current platform and viewport.
enum AppLayout {
  desktop,
  mobileExpanded,
  mobileCompact;

  bool get split => this != mobileCompact;

  static bool nativeDesktop(TargetPlatform platform, {required bool web}) =>
      !web &&
      switch (platform) {
        TargetPlatform.linux ||
        TargetPlatform.macOS ||
        TargetPlatform.windows => true,
        _ => false,
      };

  static bool get isDesktop =>
      nativeDesktop(defaultTargetPlatform, web: kIsWeb);

  static AppLayout resolve(
    TargetPlatform platform, {
    required bool web,
    required double width,
  }) {
    if (nativeDesktop(platform, web: web)) {
      return desktop;
    }
    return _mobile(width);
  }

  static AppLayout _mobile(double width) =>
      width >= mobileExpandedWidth ? mobileExpanded : mobileCompact;

  static AppLayout of(BuildContext context) {
    if (isDesktop) return desktop;
    final view = View.maybeOf(context);
    final media = MediaQuery.maybeSizeOf(context);
    final width = view != null
        ? view.physicalSize.width / view.devicePixelRatio
        : media?.width ?? 0;
    return _mobile(width);
  }
}
