// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Host command lookup for Linux callers.

import 'dart:io';

import 'package:resonchat/platform/linux_cli_types.dart';

/// Absolute path to [name] on PATH / common dirs, or `null`.
Future<String?> linuxCliPath(String name) async {
  if (name.isEmpty || name.contains('/')) return null;

  final seen = <String>{};
  final dirs = <String>[
    ...?(Platform.environment['PATH']?.split(':')),
    '/usr/bin',
    '/bin',
    '/usr/local/bin',
  ];
  for (final dir in dirs) {
    if (dir.isEmpty || !seen.add(dir)) continue;
    final path = '$dir/$name';
    if (await File(path).exists()) return path;
  }
  return null;
}

Future<void> ensureLinuxXdgOpen() async {
  if (Platform.isLinux && await linuxCliPath('xdg-open') == null) {
    throw MissingLinuxCli(const ['xdg-open']);
  }
}
