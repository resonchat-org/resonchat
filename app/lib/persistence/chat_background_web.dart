// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'package:resonchat/platform/web_files.dart';

Future<web.FileSystemDirectoryHandle> _directory() async {
  final root = await web.window.navigator.storage.getDirectory().toDart;
  return root
      .getDirectoryHandle(
        'resonchat-backgrounds',
        web.FileSystemGetDirectoryOptions(create: true),
      )
      .toDart;
}

Future<Uint8List?> readBackgroundFile(String name, int limit) async {
  final handle = await (await _directory()).getFileHandle(name).toDart;
  final file = await handle.getFile().toDart;
  if (file.size > limit) return null;
  return (await file.arrayBuffer().toDart).toDart.asUint8List();
}

Future<void> writeBackgroundFile(String name, Uint8List sealed) async {
  await writePrivateFile(await _directory(), name, Stream.value(sealed));
}

Future<void> deleteBackgroundFile(String name) async {
  await (await _directory()).removeEntry(name).toDart;
}
