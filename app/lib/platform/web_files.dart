// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'package:resonchat/persistence/encrypted_stream.dart';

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
