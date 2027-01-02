// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<File> _file(String name) async {
  final root = await getApplicationSupportDirectory();
  return File(p.join(root.path, 'backgrounds', name));
}

Future<Uint8List?> readBackgroundFile(String name, int limit) async {
  final file = await _file(name);
  if (!await file.exists() || await file.length() > limit) return null;
  return file.readAsBytes();
}

Future<void> writeBackgroundFile(String name, Uint8List sealed) async {
  final file = await _file(name);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(sealed, flush: true);
}

Future<void> deleteBackgroundFile(String name) async {
  final file = await _file(name);
  if (await file.exists()) await file.delete();
}
