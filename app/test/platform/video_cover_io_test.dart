// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:resonchat/platform/linux_cli_io.dart';
import 'package:resonchat/platform/video_cover_io.dart';

void main() {
  test('desktop extracts a bounded JPEG and rejects invalid media', () async {
    final ffmpeg = await linuxCliPath('ffmpeg');
    if (ffmpeg == null) {
      markTestSkipped('FFmpeg unavailable');
      return;
    }
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final video = File('${dir.path}/one frame.mp4');
    final result = await Process.run(ffmpeg, [
      '-f',
      'lavfi',
      '-i',
      'color=blue:size=640x360',
      '-frames:v',
      '1',
      '-c:v',
      'mpeg4',
      video.path,
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    final bytes = await desktopVideoCover(ffmpeg, video.path, 320, 240);
    final frame = img.decodeJpg(bytes!)!;
    expect((frame.width, frame.height), (320, 180));
    expect(frame.getPixel(50, 50).b, greaterThan(200));
    final large = await desktopVideoCover(ffmpeg, video.path, 1280, 720);
    final natural = img.decodeJpg(large!)!;
    expect((natural.width, natural.height), (640, 360));
    await video.writeAsString('invalid video');
    expect(await desktopVideoCover(ffmpeg, video.path, 320, 240), isNull);
  }, skip: !Platform.isLinux);
}
