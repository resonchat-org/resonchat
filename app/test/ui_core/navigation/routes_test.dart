// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/navigation/routes.dart';
import 'package:resonchat/ui_core/theme/motion.dart';

void main() {
  test('workspace tabs use the shared mobile page route', () {
    for (final name in ['/chats', '/contacts', '/blogs', '/spaces', '/me']) {
      final route = buildAppRoute(RouteSettings(name: name));
      expect(route, isA<AppPageRoute<void>>(), reason: name);
    }
  });
}
