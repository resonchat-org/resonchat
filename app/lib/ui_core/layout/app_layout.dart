// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

const mobileExpandedWidth = 840.0;

/// Debug-only switch used by `debug_mobile.sh` to preview the mobile shell
/// in a native desktop build.
const _forceMobileLayout = bool.fromEnvironment(
  'RESONCHAT_FORCE_MOBILE_LAYOUT',
);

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

  /// Native desktop platform, regardless of the debug layout override.
  static bool get isNativeDesktop =>
      nativeDesktop(defaultTargetPlatform, web: kIsWeb);

  /// Whether the app should use the desktop workspace.
  static bool get isDesktop => !_forceMobileLayout && isNativeDesktop;

  static AppLayout resolve(
    TargetPlatform platform, {
    required bool web,
    required double width,
  }) {
    if (!_forceMobileLayout && nativeDesktop(platform, web: web)) {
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
