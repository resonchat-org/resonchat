// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Entry point: detect tiling Wayland/X11 desktops that manage windows
// themselves. Web has no native desktop environment and resolves to false.

export 'package:resonchat/platform/tiling_desktop_stub.dart'
    if (dart.library.io) 'package:resonchat/platform/tiling_desktop_io.dart';
