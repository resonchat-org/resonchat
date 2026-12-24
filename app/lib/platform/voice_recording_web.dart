// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Web: `record` returns a blob: URL from stop(); fetch bytes then revoke.

import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:record/record.dart';
import 'package:web/web.dart' as web;

import 'package:resonchat/platform/linux_cli_types.dart';

Future<StopCapture?> startLinuxVoiceCapture(
  RecordConfig config,
  String path, {
  Future<void>? cancelled,
}) async => null;

/// Empty path — MediaRecorder writes to an in-memory blob.
Future<String> prepareRecordingPath(String extension) async => '';

Future<Uint8List?> readRecordingBytes(String path) async {
  final resp = await http.get(Uri.parse(path));
  return resp.statusCode >= 200 && resp.statusCode < 300
      ? resp.bodyBytes
      : null;
}

Future<void> discardRecordingPath(String path) async {
  if (!path.startsWith('blob:')) return;
  try {
    web.URL.revokeObjectURL(path);
  } catch (_) {}
}
