// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

Future<Uint8List?> readBackgroundFile(String name, int limit) async => null;

Future<void> writeBackgroundFile(String name, Uint8List sealed) async =>
    throw UnsupportedError('No wallpaper storage available');

Future<void> deleteBackgroundFile(String name) async {}
