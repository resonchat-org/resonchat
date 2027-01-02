// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:web/web.dart' as web;

import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/persistence/media_crypto.dart';
import 'package:resonchat/platform/web_files.dart';
import 'package:resonchat/security/vault.dart';

/// OPFS stores ciphertext separately. IndexedDB stores the encrypted blob.
extension type _Entry._(JSObject _) implements JSObject {
  external factory _Entry({web.Blob? blob});
  external web.Blob? get blob;
}

class MediaStore {
  MediaStore({this.useOpfs = true, web.IDBFactory Function()? indexedDB})
    : _indexedDB = indexedDB ?? (() => web.window.indexedDB);

  final web.IDBFactory Function() _indexedDB;
  final bool useOpfs;
  static const _store = 'attachments';
  final _paths = <String>{};
  Future<void>? _ready;
  late web.IDBDatabase _db;
  Map<String, _Entry>? _session;
  web.FileSystemDirectoryHandle? _directory;

  final _downloads = <void Function()>{};
  int _generation = 0;
  Future<void> clearViewerFiles() async {
    _generation++;
    for (final release in _downloads.toList()) {
      release();
    }
  }

  Future<void> initialize() => _ready ??= _open();

  Future<void> _open() async {
    try {
      final request = _indexedDB().open('resonchat-media', 1);
      final opened = Completer<web.IDBDatabase>();
      request.onupgradeneeded = (web.Event _) {
        (request.result as web.IDBDatabase).createObjectStore(_store);
      }.toJS;
      request.onsuccess = (web.Event _) {
        opened.complete(request.result as web.IDBDatabase);
      }.toJS;
      request.onerror = (web.Event _) {
        opened.completeError(request.error!);
      }.toJS;
      _db = await opened.future;
    } catch (error) {
      // Storage may be blocked for this origin. Do not block login or write
      // OPFS files whose keys cannot survive the session.
      Logger('MediaStore').warning('Attachments are session-only', error);
      _session = {};
      return;
    }
    try {
      final keys =
          await _run((store) => store.getAllKeys()) as JSArray<JSString>;
      _paths.addAll(keys.toDart.map((id) => id.toDart));
    } catch (_) {
      _db.close();
      _ready = null;
      rethrow;
    }
    if (useOpfs) {
      try {
        final root = await web.window.navigator.storage.getDirectory().toDart;
        _directory = await root
            .getDirectoryHandle(
              'resonchat-media',
              web.FileSystemGetDirectoryOptions(create: true),
            )
            .toDart;
      } catch (_) {
        // Some private browsing modes only allow IndexedDB.
      }
    }
  }

  // Request success alone doesn't guarantee a committed write (e.g. quota).
  Future<JSAny?> _run(
    web.IDBRequest Function(web.IDBObjectStore) issue, {
    bool write = false,
  }) {
    final tx = _db.transaction(_store.toJS, write ? 'readwrite' : 'readonly');
    final request = issue(tx.objectStore(_store));
    final done = Completer<JSAny?>();
    tx.oncomplete = (web.Event _) {
      done.complete(request.result);
    }.toJS;
    tx.onabort = (web.Event _) {
      done.completeError(
        tx.error ?? StateError('Attachment transaction aborted'),
      );
    }.toJS;
    return done.future;
  }

  bool existsSync(String path) =>
      _paths.contains(path) &&
      (_directory != null || !path.startsWith('opfs_'));

  Future<String> writeBytes(Uint8List bytes, String preferredName) =>
      writeStream(Stream.value(bytes), preferredName);

  Future<String> writeStream(
    Stream<Uint8List> input,
    String preferredName,
  ) async {
    final started = Vault.instance.session;
    await initialize();
    final directory = _directory;
    final session = _session;
    final prefix = session != null
        ? 'mem'
        : directory == null
        ? 'idb'
        : 'opfs';
    final path = '${prefix}_${web.window.crypto.randomUUID()}';
    final blocks = mediaBlocks(
      started,
      () => Vault.instance.derive('media/$path'),
      (key) => sealBlocks(splitBlocks(input), key, utf8.encode(path)),
    );
    web.Blob? blob;
    if (directory != null) {
      await writePrivateFile(directory, path, blocks);
    } else {
      blob = await blobFromStream(blocks);
    }
    try {
      Vault.instance.checkSession(started);
      final entry = _Entry(blob: blob);
      if (session != null) {
        session[path] = entry;
      } else {
        await _run((store) => store.add(entry, path.toJS), write: true);
      }
    } catch (_) {
      if (directory != null) await directory.removeEntry(path).toDart;
      rethrow;
    }
    _paths.add(path);
    try {
      Vault.instance.checkSession(started);
    } catch (_) {
      await deletePath(path);
      rethrow;
    }
    return path;
  }

  Future<String> copyLocal(String sourcePath, {String? preferredName}) =>
      writeStream(openRead(sourcePath), preferredName ?? 'file');

  bool _missing(Object error) =>
      (error as JSAny).isA<web.DOMException>() &&
      (error as web.DOMException).name == 'NotFoundError';

  Future<web.File> _readFile(String path) async {
    final directory = _directory;
    if (directory == null) throw StateError('OPFS unavailable');
    try {
      final file = await directory.getFileHandle(path).toDart;
      return await file.getFile().toDart;
    } catch (e) {
      if (_missing(e)) {
        await _forget(path);
        throw const FormatException('Missing attachment');
      }
      rethrow;
    }
  }

  Future<int?> storedSize(String path) async {
    await initialize();
    if (!existsSync(path)) return null;
    final session = _session;
    final entry = session == null
        ? await _run((s) => s.get(path.toJS)) as _Entry?
        : session[path];
    if (entry == null) return null;
    try {
      return (entry.blob ?? await _readFile(path)).size;
    } on FormatException {
      return null;
    }
  }

  Future<void> removeStoredFile(String path) async {
    await initialize();
    if (!_paths.contains(path)) return;
    if (path.startsWith('opfs_')) {
      final directory = _directory;
      if (directory == null) throw StateError('OPFS unavailable');
      try {
        await directory.removeEntry(path).toDart;
      } catch (error) {
        // Browser eviction can happen between the usage scan and cleanup.
        if (!_missing(error)) rethrow;
      }
    }
    await _forget(path);
  }

  Stream<Uint8List> openRead(String path) async* {
    final started = Vault.instance.session;
    await initialize();
    final session = _session;
    final entry = session == null
        ? await _run((s) => s.get(path.toJS)) as _Entry?
        : session[path];
    if (entry == null) {
      _paths.remove(path);
      throw const FormatException('Missing attachment');
    }
    final blob = entry.blob ?? await _readFile(path);
    final reader = ByteReader(readBlob(blob));
    try {
      yield* mediaBlocks(
        started,
        () => Vault.instance.derive('media/$path'),
        (key) => openBlocks(reader, key, utf8.encode(path)),
      );
    } finally {
      await reader.cancel();
    }
  }

  Future<Uint8List?> readBytes(String path) async {
    final started = Vault.instance.session;
    await initialize();
    Vault.instance.checkSession(started);
    if (!existsSync(path)) return null;
    return collectMedia(openRead(path));
  }

  Future<void> _forget(String path) async {
    if (_session case final session?) {
      session.remove(path);
    } else {
      await _run((s) => s.delete(path.toJS), write: true);
    }
    _paths.remove(path);
  }

  Future<void> deletePath(String path) async {
    await initialize();
    if (!_paths.contains(path)) return;
    // Remove the index entry even if the browser can no longer access OPFS.
    await _forget(path);
    if (path.startsWith('opfs_') && _directory != null) {
      try {
        await _directory!.removeEntry(path).toDart;
      } catch (error) {
        Logger('MediaStore')
            .warning('Cannot remove encrypted attachment', error);
      }
    }
  }

  Future<void> deletePaths(Iterable<String> paths) async {
    for (final path in paths) {
      await deletePath(path);
    }
  }

  Future<String> forViewer(String path, String preferredName) async => path;

  Future<Uri> previewPng(Uint8List png) async =>
      Uri.dataFromBytes(png, mimeType: 'image/png');

  /// The browser controls the destination and does not report completion.
  Future<String> copyToPublic(
    String sourcePath, {
    String? mime,
    String? preferredName,
  }) async {
    final name = preferredName == null || preferredName.isEmpty
        ? 'file'
        : preferredName;
    final generation = _generation;
    final blob = await blobFromStream(openRead(sourcePath));
    if (generation != _generation || !Vault.instance.unlocked) {
      throw StateError('Session closed');
    }
    final revoke = startDownload(blob, name);
    late final Timer timer;
    void release() {
      timer.cancel();
      _downloads.remove(release);
      revoke();
    }

    _downloads.add(release);
    timer = Timer(const Duration(minutes: 1), release);
    return name;
  }
}

final mediaStore = MediaStore();
