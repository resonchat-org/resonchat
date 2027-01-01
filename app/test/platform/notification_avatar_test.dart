// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/notification_avatar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final png = img.encodePng(
    img.Image(width: 2, height: 1)..setPixelRgb(0, 0, 10, 20, 30),
  );
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('Linux receives RGBA pixels and the decoded row stride', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final avatar = await NotificationAvatar.prepare(png, 'Room');
    final icon = avatar!.linux!.iconData;
    expect(icon.width, 2);
    expect(icon.height, 1);
    expect(icon.rowStride, 8);
    expect(icon.data, [10, 20, 30, 255, 0, 0, 0, 255]);
  });

  test('Windows and Apple use private, short-lived PNG files', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => dir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final windows = (await NotificationAvatar.prepare(png, 'Room'))!.windows!;
    expect(windows.placement, WindowsImagePlacement.appLogoOverride);
    expect(windows.crop, WindowsImageCrop.circle);
    expect(await File.fromUri(windows.uri).readAsBytes(), png);
    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      debugDefaultTargetPlatformOverride = platform;
      final photo = (await NotificationAvatar.prepare(png, 'Room'))!.darwin!;
      expect(photo.hideThumbnail, isFalse);
      expect(photo.filePath, endsWith('.png'));
      expect(await File(photo.filePath).readAsBytes(), png);
    }
    await mediaStore.clearViewerFiles();
    expect(await dir.list().isEmpty, isTrue);
  });
}
