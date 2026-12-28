// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:package_info_plus/package_info_plus.dart';

Future<String?> installedAppVersion() async {
  try {
    final version = (await PackageInfo.fromPlatform()).version.trim();
    return version.isEmpty ? null : version;
  } catch (_) {
    return null;
  }
}

/// Only expose a platform family, never the user agent or build number.
String get systemFamily => switch (defaultTargetPlatform) {
  TargetPlatform.android => 'Android',
  TargetPlatform.iOS => 'iOS',
  TargetPlatform.windows => 'Windows',
  TargetPlatform.macOS => 'macOS',
  TargetPlatform.linux => 'Linux',
  TargetPlatform.fuchsia => 'Fuchsia',
};

String get xmppClientType => kIsWeb
    ? 'web'
    : switch (defaultTargetPlatform) {
        TargetPlatform.android || TargetPlatform.iOS => 'phone',
        _ => 'pc',
      };
