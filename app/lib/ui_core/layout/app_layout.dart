// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

const mobileExpandedWidth = 840.0;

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

  static AppLayout resolve(
    TargetPlatform platform, {
    required bool web,
    required double width,
  }) {
    if (nativeDesktop(platform, web: web)) return desktop;
    return width >= mobileExpandedWidth ? mobileExpanded : mobileCompact;
  }

  static AppLayout of(BuildContext context) => resolve(
    defaultTargetPlatform,
    web: kIsWeb,
    width: MediaQuery.sizeOf(context).width,
  );
}
