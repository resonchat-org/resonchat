// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

export 'package:resonchat/platform/linux_voice_capture.dart'
    show startLinuxVoiceCapture;

Future<String> prepareRecordingPath(String extension) async {
  final dir = await getTemporaryDirectory();
  return p.join(
    dir.path,
    'voice_${DateTime.now().millisecondsSinceEpoch}.$extension',
  );
}

Future<Uint8List?> readRecordingBytes(String path) async {
  try {
    return await File(path).readAsBytes();
  } on PathNotFoundException {
    return null;
  }
}

Future<void> discardRecordingPath(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // Best effort, including when capture failed before creating a file.
  }
}
