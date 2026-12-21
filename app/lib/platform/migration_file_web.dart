// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:file_picker_web/file_picker_web.dart';
import 'package:web/web.dart' as web;

import 'package:resonchat/platform/web_files.dart';

const migrationPickerOptions = FilePickerWebOptions(
  // file_picker_web 4.1 still defaults to preloading files under 2 GiB.
  // ignore: deprecated_member_use
  withData: false,
);

Future<web.FileSystemFileHandle> _write(
  String name,
  Stream<Uint8List> bytes,
) async {
  final root = await web.window.navigator.storage.getDirectory().toDart;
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

Future<bool> saveMigrationFile(
  String name,
  String title,
  Stream<Uint8List> bytes,
  Future<bool> Function() confirmDownload,
) async {
  final root = await web.window.navigator.storage.getDirectory().toDart;
  final tempName = 'migration-${web.window.crypto.randomUUID()}';
  final tmp = await _write(tempName, bytes);
  void Function()? release;
  try {
    release = startDownload(await tmp.getFile().toDart, name);
    // The browser exposes no success or cancellation event for a download.
    return await confirmDownload();
  } finally {
    release?.call();
    await root.removeEntry(tempName).toDart;
  }
}

Future<({Stream<Uint8List> Function() read, Future<void> Function() delete})>
stageMigration(Stream<Uint8List> bytes) async {
  final root = await web.window.navigator.storage.getDirectory().toDart;
  final name = 'migration-${web.window.crypto.randomUUID()}';
  final tmp = await _write(name, bytes);
  Stream<Uint8List> read() async* {
    final file = await tmp.getFile().toDart;
    yield* readBlob(file);
  }

  return (
    read: read,
    delete: () async {
      await root.removeEntry(name).toDart;
    },
  );
}

extension type _Source._(JSObject _) implements JSObject {
  external factory _Source({required JSFunction pull});
}

Stream<Uint8List> inflateMigration(Stream<Uint8List> bytes) async* {
  final input = StreamIterator(bytes);
  Future<void> pull(web.ReadableStreamDefaultController sink) async {
    if (await input.moveNext()) {
      sink.enqueue(input.current.toJS);
    } else {
      sink.close();
    }
  }

  final source = web.ReadableStream(
    _Source(
      pull: ((web.ReadableStreamDefaultController sink) => pull(
        sink,
      ).toJS).toJS,
    ),
  );
  final gzip = web.DecompressionStream('gzip');
  final reader = web.ReadableStreamDefaultReader(
    source.pipeThrough(
      web.ReadableWritablePair(
        readable: gzip.readable,
        writable: gzip.writable,
      ),
    ),
  );
  try {
    while (true) {
      final result = await reader.read().toDart;
      if (result.done) break;
      yield (result.value as JSUint8Array).toDart;
    }
  } finally {
    await input.cancel();
    await reader.cancel().toDart;
  }
}
