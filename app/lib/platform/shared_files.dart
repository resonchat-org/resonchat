// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:cross_file/cross_file.dart';
import 'package:mime/mime.dart';
import 'package:pasteboard/pasteboard.dart';

const shareChannel = MethodChannel('org.resonchat.resonchat/share');
List<XFile> sharedFiles(Map<dynamic, dynamic> data) {
  final files = <XFile>[];
  for (final item in data['files'] as List) {
    final name = item['name'] as String;
    files.add(
      XFile.fromData(item['bytes'] as Uint8List, name: name, path: name),
    );
  }
  return files;
}

Future<List<XFile>> clipboardFiles() async {
  final files = <XFile>[];
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    final data = await shareChannel.invokeMapMethod('clipboard');
    if (data != null) files.addAll(sharedFiles(data));
  } else if (!kIsWeb) {
    try {
      for (final path in await Pasteboard.files()) {
        final local = path.startsWith('file:')
            ? Uri.parse(path).toFilePath()
            : path;
        if (local.startsWith('/') ||
            RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(local)) {
          files.add(XFile(local));
        }
      }
    } catch (_) {}
  }
  if (files.isEmpty) {
    try {
      final bytes = await Pasteboard.image;
      if (bytes != null && bytes.isNotEmpty) {
        final mime = lookupMimeType('', headerBytes: bytes);
        final name =
            'clipboard.${mime == 'image/jpeg'
                ? 'jpg'
                : mime == 'image/webp'
                ? 'webp'
                : 'png'}';
        files.add(XFile.fromData(bytes, name: name, path: name));
      }
    } catch (_) {}
  }
  return files;
}
