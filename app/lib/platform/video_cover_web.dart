// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'package:resonchat/platform/web_files.dart';

Future<Uint8List?> extractVideoCover(
  Stream<Uint8List> source,
  String mime,
  int width,
  int height,
) async {
  final url = web.URL.createObjectURL(await blobFromStream(source, type: mime));
  final video = web.HTMLVideoElement()
    ..muted = true
    ..playsInline = true;
  final ready = Completer<bool>();
  final loaded = video.onLoadedData.listen((_) {
    if (!ready.isCompleted) ready.complete(true);
  });
  final error = video.onError.listen((_) {
    if (!ready.isCompleted) ready.complete(false);
  });
  try {
    video.src = url;
    if (!await ready.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => false,
    )) {
      return null;
    }
    if (video.videoWidth == 0 || video.videoHeight == 0) return null;
    final scale = math.min(
      1.0,
      math.min(width / video.videoWidth, height / video.videoHeight),
    );
    final canvas = web.HTMLCanvasElement()
      ..width = math.max(1, (video.videoWidth * scale).round())
      ..height = math.max(1, (video.videoHeight * scale).round());
    final context = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    context.drawImage(video, 0, 0, canvas.width, canvas.height);
    return base64Decode(canvas.toDataURL('image/jpeg').split(',').last);
  } finally {
    await loaded.cancel();
    await error.cancel();
    video.removeAttribute('src');
    video.load();
    web.URL.revokeObjectURL(url);
  }
}
