// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'package:resonchat/persistence/encrypted_stream.dart';

Future<web.FileSystemFileHandle> writePrivateFile(
  web.FileSystemDirectoryHandle root,
  String name,
  Stream<Uint8List> bytes,
) async {
  final tmp = await root
      .getFileHandle(name, web.FileSystemGetFileOptions(create: true))
      .toDart;
  try {
    final sink = await tmp.createWritable().toDart;
    try {
      await for (final block in bytes) {
        await sink.write(block.toJS).toDart;
      }
      await sink.close().toDart;
    } catch (_) {
      await sink.abort().toDart;
      rethrow;
    }
    return tmp;
  } catch (_) {
    await root.removeEntry(name).toDart;
    rethrow;
  }
}

/// Hand each block to the browser before reading the next one. This avoids
/// retaining a second full copy of the file in Dart while assembling a Blob.
Future<web.Blob> blobFromStream(
  Stream<Uint8List> blocks, {
  String type = '',
}) async {
  final parts = <JSAny>[];
  await for (final block in blocks) {
    parts.add(web.Blob([block.toJS].toJS));
  }
  return web.Blob(parts.toJS, web.BlobPropertyBag(type: type));
}

Stream<Uint8List> readBlob(web.Blob file) async* {
  for (var i = 0; i < file.size; i += streamBlockSize) {
    yield (await file.slice(i, i + streamBlockSize).arrayBuffer().toDart).toDart
        .asUint8List();
  }
}

/// The caller decides when the browser has had enough time to read the URL.
void Function() startDownload(web.Blob file, String name) {
  final url = web.URL.createObjectURL(file);
  void release() => web.URL.revokeObjectURL(url);
  try {
    web.HTMLAnchorElement()
      ..href = url
      ..download = name
      ..click();
    return release;
  } catch (_) {
    release();
    rethrow;
  }
}
