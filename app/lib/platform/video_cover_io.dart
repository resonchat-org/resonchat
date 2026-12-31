// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'package:path_provider/path_provider.dart';

import 'package:resonchat/platform/linux_cli_io.dart';

const _channel = MethodChannel('org.resonchat.resonchat/video_cover');

/// Decoders need seekable input. Use the viewer cache so startup cleanup
/// also covers interruptions while extracting a frame.
Future<Uint8List?> extractVideoCover(
  Stream<Uint8List> source,
  String mime,
  int width,
  int height,
) async {
  final executable = Platform.isLinux ? await linuxCliPath('ffmpeg') : null;
  if (Platform.isLinux && executable == null) return null;
  final cache = await getApplicationCacheDirectory();
  final dir = await cache.createTemp('resonchat-view-');
  try {
    final suffix = switch (mime) {
      'video/quicktime' => 'mov',
      'video/webm' => 'webm',
      'video/x-matroska' => 'mkv',
      'video/x-msvideo' => 'avi',
      _ => 'mp4',
    };
    final file = File('${dir.path}/video.$suffix');
    final sink = file.openWrite();
    try {
      await sink.addStream(source);
    } finally {
      await sink.close();
    }
    if (Platform.isLinux || Platform.isWindows) {
      return await desktopVideoCover(
        executable ?? 'ffmpeg.exe',
        file.path,
        width,
        height,
      );
    }
    return await _channel.invokeMethod<Uint8List>('frame', {
      'path': file.path,
      'width': width,
      'height': height,
    });
  } finally {
    await dir.delete(recursive: true);
  }
}

Future<Uint8List?> desktopVideoCover(
  String executable,
  String path,
  int width,
  int height,
) async {
  final process = await Process.start(executable, [
    '-nostdin',
    '-loglevel',
    'error',
    '-protocol_whitelist',
    'file',
    '-format_whitelist',
    'mov,matroska,webm,avi,mpeg,mpegts,flv,asf,ogg',
    '-threads',
    '1',
    '-i',
    path,
    '-an',
    '-sn',
    '-frames:v',
    '1',
    '-vf',
    "scale='min(iw,$width)':'min(ih,$height)':force_original_aspect_ratio=decrease",
    '-threads',
    '1',
    '-c:v',
    'mjpeg',
    '-f',
    'image2pipe',
    'pipe:1',
  ]);
  final timeout = Timer(
    const Duration(seconds: 10),
    () => process.kill(ProcessSignal.sigkill),
  );
  try {
    final bytes = BytesBuilder(copy: false);
    await Future.wait([
      process.stderr.drain<void>(),
      process.stdout.forEach(bytes.add),
    ]);
    if (await process.exitCode != 0 || bytes.isEmpty) return null;
    return bytes.takeBytes();
  } finally {
    timeout.cancel();
  }
}
