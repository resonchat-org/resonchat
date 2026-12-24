// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/platform/tiling_desktop_io.dart';

void main() {
  test('tiling compositor env markers hide the title bar', () {
    expect(
      isTilingDesktopEnvironment({'NIRI_SOCKET': '/run/user/1000/niri.sock'}),
      isTrue,
    );
    expect(isTilingDesktopEnvironment({'SWAYSOCK': '/run/sway.sock'}), isTrue);
    expect(
      isTilingDesktopEnvironment({'HYPRLAND_INSTANCE_SIGNATURE': 'abc'}),
      isTrue,
    );
    expect(isTilingDesktopEnvironment({'XDG_CURRENT_DESKTOP': 'niri'}), isTrue);
    expect(
      isTilingDesktopEnvironment({'XDG_CURRENT_DESKTOP': 'ubuntu:GNOME'}),
      isFalse,
    );
    expect(isTilingDesktopEnvironment({'XDG_CURRENT_DESKTOP': 'KDE'}), isFalse);
    expect(isTilingDesktopEnvironment(const {}), isFalse);
  });
}
