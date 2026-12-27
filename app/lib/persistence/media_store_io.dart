// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chat media lives under the app support directory (private), matching Copinc
// `getExternalFilesDir`. A permanent copy in Downloads / Pictures only happens
// when the user explicitly saves (long-press → Save).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/platform/save_destination.dart';

/// Disk-backed media cache for native platforms.
class MediaStore {
  MediaStore({Future<Directory> Function()? supportDirectory})
    : _support = supportDirectory ?? getApplicationSupportDirectory;
  final Future<Directory> Function() _support;
  static final _cipher = AesGcm.with256bits();
  static const _keyId = 'resonchat.media.v1';
  Future<SecretKey>? _key;

  Future<SecretKey> _loadKey() async {
    const storage = FlutterSecureStorage();
    final existing = await storage.read(key: _keyId);
    if (existing != null) return SecretKey(base64Decode(existing));
    final key = await _cipher.newSecretKey();
    await storage.write(
      key: _keyId,
      value: base64Encode(await key.extractBytes()),
    );
    return key;
  }

  Future<SecretKey> _secret() async {
    try {
      return await (_key ??= _loadKey());
    } catch (_) {
      _key = null;
      rethrow;
    }
  }

  Future<SecretKey> _fileKey(String name, Uint8List salt) async => Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  ).deriveKey(secretKey: await _secret(), nonce: salt, info: utf8.encode(name));

  Future<String> writeStream(
    Stream<Uint8List> input,
    String preferredName,
  ) async {
    final dir = await _mediaDir();
    final salt = Uint8List.fromList(SecretKeyData.random(length: 16).bytes);
    final name = 'rc2_${base64UrlEncode(salt)}_${_safeName(preferredName)}';
    final file = File(p.join(dir.path, name));
    final key = await _fileKey(name, salt);
    final sink = await file.open(mode: FileMode.write);
    try {
      try {
        await sink.writeFrom(salt);
        final blocks = sealBlocks(splitBlocks(input), key, utf8.encode(name));
        await for (final block in blocks) {
          await sink.writeFrom(block);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      return file.path;
    } catch (_) {
      await deletePath(file.path);
      rethrow;
    }
  }

  Stream<Uint8List> openRead(String path) async* {
    final root = await _mediaDir();
    if (p.dirname(p.normalize(path)) != root.path ||
        await FileSystemEntity.isLink(path)) {
      throw const FormatException('Invalid cache path');
    }
    final name = p.basename(path);
    final file = File(path);
    final input = file.openRead().map(
      (b) => b is Uint8List ? b : Uint8List.fromList(b),
    );
    if (name.startsWith('rc2_')) {
      final reader = ByteReader(input);
      try {
        final salt = await reader.read(16);
        yield* openBlocks(
          reader,
          await _fileKey(name, salt),
          utf8.encode(name),
        );
      } finally {
        await reader.cancel();
      }
    } else if (name.startsWith('rc1_')) {
      // Legacy files have a single trailing tag. Only feed this stream into
      // a destination that discards incomplete writes on authentication error.
      final reader = ByteReader(input);
      try {
        final nonce = await reader.read(12);
        yield* decryptGcmStream(
          reader.remaining(),
          await _secret(),
          nonce,
          utf8.encode(name),
        );
      } finally {
        await reader.cancel();
      }
    } else if (RegExp(r'^\d+_').hasMatch(name)) {
      yield* input;
    } else {
      throw const FormatException('Unknown cache file');
    }
  }

  Future<String> writeBytes(Uint8List bytes, String preferredName) async {
    if (bytes.length > streamBlockSize) {
      return writeStream(Stream.value(bytes), preferredName);
    }
    final dir = await _mediaDir();
    final name =
        'rc1_${DateTime.now().microsecondsSinceEpoch}_${_safeName(preferredName)}';
    final box = await _cipher.encrypt(
      bytes,
      secretKey: await _secret(),
      aad: utf8.encode(name),
    );
    final out = File(p.join(dir.path, name));
    await out.writeAsBytes(box.concatenation(), flush: true);
    return out.path;
  }

  Future<String> copyLocal(String sourcePath, {String? preferredName}) async =>
      writeStream(
        File(sourcePath).openRead().map((b) => Uint8List.fromList(b)),
        preferredName ?? p.basename(sourcePath),
      );

  Future<Uint8List?> readBytes(String path) async {
    final f = File(path);
    if (!await f.exists()) return null;
    final root = await _mediaDir();
    if (p.dirname(p.normalize(path)) != root.path ||
        await FileSystemEntity.isLink(path)) {
      return null;
    }
    final name = p.basename(path);
    if (name.startsWith('rc2_')) {
      try {
        final bytes = BytesBuilder(copy: false);
        await for (final block in openRead(path)) {
          bytes.add(block);
        }
        return bytes.takeBytes();
      } on SecretBoxAuthenticationError {
        return null;
      } on FormatException {
        return null;
      }
    }
    final data = await f.readAsBytes();
    // Existing cache entries used a numeric timestamp prefix.
    if (!name.startsWith('rc1_')) {
      return RegExp(r'^\d+_').hasMatch(name) ? data : null;
    }
    try {
      final box = SecretBox.fromConcatenation(
        data,
        nonceLength: _cipher.nonceLength,
        macLength: _cipher.macAlgorithm.macLength,
      );
      return Uint8List.fromList(
        await _cipher.decrypt(
          box,
          secretKey: await _secret(),
          aad: utf8.encode(name),
        ),
      );
    } on SecretBoxAuthenticationError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  // External viewers need a short-lived, clear copy, never the cache path.
  Future<String> forViewer(String path, String preferredName) async {
    final data = await readBytes(path);
    if (data == null) throw StateError('Unavailable media');
    final temp = await getApplicationCacheDirectory();
    final dir = await temp.createTemp('resonchat-view-');
    final file = File(
      p.join(
        dir.path,
        _safeName(preferredName.isEmpty ? p.basename(path) : preferredName),
      ),
    );
    await file.writeAsBytes(data, flush: true);
    Timer(const Duration(minutes: 5), () async {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        /* Viewer still has it open. */
      }
    });
    return file.path;
  }

  Future<void> initialize() async {
    unawaited(_cleanViewerFiles().catchError((Object _) {}));
  }

  Future<void> _cleanViewerFiles() async {
    final temp = await getApplicationCacheDirectory();
    await for (final f in temp.list(followLinks: false)) {
      if (f is Directory && p.basename(f.path).startsWith('resonchat-view-')) {
        try {
          await f.delete(recursive: true);
        } on FileSystemException {
          continue;
        }
      }
    }
  }

  bool existsSync(String path) => path.isNotEmpty && File(path).existsSync();

  /// Removes a private cache file. Ignores missing paths and non-owned files.
  Future<void> deletePath(String path) async {
    if (path.isEmpty || path.startsWith('mem://')) return;
    try {
      final root = await _mediaDir();
      final normalized = p.normalize(path);
      // Only unlink files under our private media tree (never user Downloads).
      if (!p.isWithin(root.path, normalized)) return;
      final file = File(normalized);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> deletePaths(Iterable<String> paths) async {
    for (final path in paths) {
      await deletePath(path);
    }
  }

  /// Copies [sourcePath] into a public Downloads/Pictures/Movies folder
  /// (Copinc `copyFileToPublic`). Returns the destination path.
  Future<String> copyToPublic(
    String sourcePath, {
    String? mime,
    String? preferredName,
  }) async {
    final data = await readBytes(sourcePath);
    if (data == null) {
      throw StateError('file not found: $sourcePath');
    }
    final suggested = _safeName(preferredName ?? p.basename(sourcePath));
    if (Platform.isMacOS) {
      final path = await macSaveDestination(suggested);
      if (path != sourcePath) await File(path).writeAsBytes(data, flush: true);
      return path;
    }
    final dir = await _publicDir(mime);
    if (!await dir.exists()) await dir.create(recursive: true);
    final name = _uniquePublicName(dir, suggested);
    final dest = File(p.join(dir.path, name));
    await dest.writeAsBytes(data, flush: true);
    return dest.path;
  }

  Future<Directory> _mediaDir() async {
    final root = await _support();
    final dir = Directory(p.join(root.path, 'media'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> _publicDir(String? mime) async {
    final downloads = await getDownloadsDirectory();
    final base =
        downloads ??
        Directory(
          p.join((await getApplicationDocumentsDirectory()).path, 'Downloads'),
        );
    final m = (mime ?? '').toLowerCase();
    if (m.startsWith('image/')) {
      return Directory(p.join(base.parent.path, 'Pictures'));
    }
    if (m.startsWith('video/')) {
      return Directory(p.join(base.parent.path, 'Movies'));
    }
    return base;
  }

  String _uniquePublicName(Directory dir, String preferred) {
    final candidate = File(p.join(dir.path, preferred));
    if (!candidate.existsSync()) return preferred;
    final stem = p.basenameWithoutExtension(preferred);
    final ext = p.extension(preferred);
    for (var i = 1; i < 1000; i++) {
      final name = '${stem}_$i$ext';
      if (!File(p.join(dir.path, name)).existsSync()) return name;
    }
    return '${DateTime.now().microsecondsSinceEpoch}_$preferred';
  }

  String _safeName(String name) {
    final base = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return base.isEmpty || base == '.' || base == '..' ? 'file' : base;
  }
}

final mediaStore = MediaStore();
