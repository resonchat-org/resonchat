// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// In-memory media cache for web (session-scoped). Paths are opaque keys
// stored in [Message.localPath].

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'package:resonchat/platform/web_files.dart';

/// Memory-backed media cache for the browser.
class MediaStore {
  Future<String> forViewer(String path, String preferredName) async => path;
  Future<void> cleanViewerFiles() async {}
  final Map<String, Uint8List> _bytes = {};
  final _files = <String, web.Blob>{};

  Stream<Uint8List> openRead(String path) async* {
    final file = _files[path];
    if (file == null) {
      yield _bytes[path]!;
      return;
    }
    yield* readBlob(file);
  }

  Future<String> writeStream(
    Stream<Uint8List> input,
    String preferredName,
  ) async {
    final id =
        'mem://${web.window.crypto.randomUUID()}_${_safeName(preferredName)}';
    final parts = <JSAny>[];
    await for (final bytes in input) {
      parts.add(web.Blob(<JSAny>[bytes.toJS].toJS));
    }
    _files[id] = web.Blob(parts.toJS);
    return id;
  }

  Future<String> writeBytes(Uint8List bytes, String preferredName) async {
    final key =
        'mem://${web.window.crypto.randomUUID()}_${_safeName(preferredName)}';
    _bytes[key] = bytes;
    return key;
  }

  Future<String> copyLocal(String sourcePath, {String? preferredName}) async {
    final blob = _files[sourcePath];
    if (blob != null) {
      final key =
          'mem://${web.window.crypto.randomUUID()}_${_safeName(preferredName ?? 'file')}';
      _files[key] = blob;
      return key;
    }
    final existing = _bytes[sourcePath];
    if (existing == null) {
      throw StateError('unknown media path: $sourcePath');
    }
    return writeBytes(existing, preferredName ?? 'file');
  }

  Future<Uint8List?> readBytes(String path) async {
    final file = _files[path];
    if (file == null) return _bytes[path];
    return (await file.arrayBuffer().toDart).toDart.asUint8List();
  }

  bool existsSync(String path) =>
      _files.containsKey(path) || _bytes.containsKey(path);

  Future<void> deletePath(String path) async {
    _bytes.remove(path);
    _files.remove(path);
  }

  Future<void> deletePaths(Iterable<String> paths) async {
    for (final path in paths) {
      await deletePath(path);
    }
  }

  /// The browser controls the destination and does not report completion.
  Future<String> copyToPublic(
    String sourcePath, {
    String? mime,
    String? preferredName,
  }) async {
    final name = preferredName == null || preferredName.isEmpty
        ? 'file'
        : preferredName;
    final file = _files[sourcePath];
    final bytes = _bytes[sourcePath];
    if (file == null && bytes == null) throw StateError('Missing attachment');
    final blob = file ?? web.Blob(<JSAny>[bytes!.toJS].toJS);
    final release = startDownload(blob, name);
    Timer(const Duration(minutes: 1), release);
    return name;
  }

  String _safeName(String name) {
    final base = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return base.isEmpty ? 'file' : base;
  }
}

final mediaStore = MediaStore();
