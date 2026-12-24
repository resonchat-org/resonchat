// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Detect tiling desktop environments whose compositor already owns window
// management. On these desktops a Flutter-drawn title bar only costs vertical
// space and duplicates the compositor's own title/focus UI.

import 'dart:io';

/// Environment variables set by common tiling compositors.
const _socketMarkers = <String>[
  'NIRI_SOCKET',
  'SWAYSOCK',
  'I3SOCK',
  'HYPRLAND_INSTANCE_SIGNATURE',
  'RIVER_SOCKET',
];

/// Desktop/session identifiers used by tiling window managers and compositors.
const _tilingDesktopNames = <String>{
  'niri',
  'sway',
  'hyprland',
  'i3',
  'river',
  'wayfire',
  'awesome',
  'bspwm',
  'dwm',
  'xmonad',
  'qtile',
  'herbstluftwm',
  'spectrwm',
  'stumpwm',
  'dwl',
};

bool get isTilingDesktop {
  // Widget tests inherit the developer's environment; keep the bar visible
  // there and exercise the detector with explicit maps instead.
  if (Platform.environment.containsKey('FLUTTER_TEST')) return false;
  return isTilingDesktopEnvironment(Platform.environment);
}

/// Pure environment detector so the rules can be unit-tested without spawning
/// a compositor.
bool isTilingDesktopEnvironment(Map<String, String> environment) {
  for (final marker in _socketMarkers) {
    if ((environment[marker] ?? '').trim().isNotEmpty) return true;
  }
  bool matchesDesktop(String? value) {
    if (value == null) return false;
    return value
        .toLowerCase()
        .split(RegExp(r'[:;]'))
        .any(_tilingDesktopNames.contains);
  }

  return matchesDesktop(environment['XDG_CURRENT_DESKTOP']) ||
      matchesDesktop(environment['XDG_SESSION_DESKTOP']) ||
      matchesDesktop(environment['DESKTOP_SESSION']);
}
