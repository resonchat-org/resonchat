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
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/persistence/media_crypto.dart';
import 'package:resonchat/platform/save_destination.dart';
import 'package:resonchat/security/vault.dart';

/// Disk-backed media cache for native platforms.
class MediaStore {
  MediaStore({Future<Directory> Function()? supportDirectory})
    : _support = supportDirectory ?? getApplicationSupportDirectory;
  final Future<Directory> Function() _support;
  static final _cipher = AesGcm.with256bits();

  Future<SecretKey> _fileKey(String name, Uint8List salt) =>
      Vault.instance.withKey(
        'media',
        (root) => Hkdf(
          hmac: Hmac.sha256(),
          outputLength: 32,
        ).deriveKey(secretKey: root, nonce: salt, info: utf8.encode(name)),
      );

  Future<String> writeStream(
    Stream<Uint8List> input,
    String preferredName,
  ) async {
    final session = Vault.instance.session;
    final dir = await _mediaDir();
    final salt = Uint8List.fromList(SecretKeyData.random(length: 16).bytes);
    final name = 'rc2_${base64UrlEncode(salt)}_${_safeName(preferredName)}';
    final file = File(p.join(dir.path, name));
    final sink = await file.open(mode: FileMode.write);
    try {
      try {
        await sink.writeFrom(salt);
        final blocks = mediaBlocks(
          session,
          () => _fileKey(name, salt),
          (key) => sealBlocks(splitBlocks(input), key, utf8.encode(name)),
        );
        await for (final block in blocks) {
          await sink.writeFrom(block);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      Vault.instance.checkSession(session);
      return file.path;
    } catch (_) {
      await deletePath(file.path);
      rethrow;
    }
  }

  Stream<Uint8List> openRead(String path) async* {
    final session = Vault.instance.session;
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
    final reader = ByteReader(input);
    try {
      if (name.startsWith('rc2_')) {
        final salt = await reader.read(16);
        yield* mediaBlocks(
          session,
          () => _fileKey(name, salt),
          (key) => openBlocks(reader, key, utf8.encode(name)),
        );
      } else if (name.startsWith('rc1_')) {
        // Legacy files have a single trailing tag. Discard incomplete output.
        final nonce = await reader.read(12);
        yield* mediaBlocks(
          session,
          () => Vault.instance.derive('media'),
          (key) => decryptGcmStream(
            reader.remaining(),
            key,
            nonce,
            utf8.encode(name),
          ),
        );
      } else {
        throw const FormatException('Unknown cache file');
      }
    } finally {
      await reader.cancel();
    }
  }

  Future<String> writeBytes(Uint8List bytes, String preferredName) =>
      writeStream(Stream.value(bytes), preferredName);

  Future<String> copyLocal(String sourcePath, {String? preferredName}) async =>
      writeStream(
        File(sourcePath).openRead().map((b) => Uint8List.fromList(b)),
        preferredName ?? p.basename(sourcePath),
      );

  Future<Uint8List?> readBytes(String path) async {
    final session = Vault.instance.session;
    final file = File(path);
    if (!await file.exists()) return null;
    final name = p.basename(path);
    if (name.startsWith('rc2_')) {
      Vault.instance.checkSession(session);
      return collectMedia(openRead(path));
    }
    if (!name.startsWith('rc1_') ||
        p.dirname(p.normalize(path)) != (await _mediaDir()).path ||
        await FileSystemEntity.isLink(path)) {
      return null;
    }
    try {
      final box = SecretBox.fromConcatenation(
        await file.readAsBytes(),
        nonceLength: _cipher.nonceLength,
        macLength: _cipher.macAlgorithm.macLength,
      );
      Vault.instance.checkSession(session);
      return Uint8List.fromList(
        await Vault.instance.withKey(
          'media',
          (key) => _cipher.decrypt(box, secretKey: key, aad: utf8.encode(name)),
        ),
      );
    } on SecretBoxAuthenticationError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  // External viewers need a short-lived, clear copy, never the cache path.
  Future<String> forViewer(String path, String preferredName) => _viewerFile(
    preferredName.isEmpty ? p.basename(path) : preferredName,
    openRead(path),
  );

  /// System notification APIs may read the image after show() returns.
  Future<Uri> previewPng(Uint8List png) async =>
      Uri.file(await _viewerFile('preview.png', Stream.value(png)));

  /// Do not expose a partial file. Authentication can fail at the very end
  /// of the stream, including for legacy attachments with a single tag.
  Future<File> _stageFile(String name, Stream<Uint8List> blocks) async {
    final session = Vault.instance.session;
    final generation = _viewerGeneration;
    final temp = await getApplicationCacheDirectory();
    final dir = await temp.createTemp('resonchat-view-');
    final file = File(p.join(dir.path, _safeName(name)));
    try {
      Vault.instance.checkSession(session);
      final sink = await file.open(mode: FileMode.write);
      try {
        await for (final block in blocks) {
          Vault.instance.checkSession(session);
          if (generation != _viewerGeneration) {
            throw StateError('Viewer closed');
          }
          await sink.writeFrom(block);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      Vault.instance.checkSession(session);
      if (generation != _viewerGeneration) throw StateError('Viewer closed');
      return file;
    } catch (_) {
      await _discardStage(dir);
      rethrow;
    }
  }

  Future<String> _viewerFile(String name, Stream<Uint8List> blocks) async {
    final file = await _stageFile(name, blocks);
    Timer(const Duration(minutes: 5), () => _discardStage(file.parent));
    return file.path;
  }

  Future<void> _discardStage(Directory dir) async {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Already cleared or still in use. Startup retries leftover directories.
    }
  }

  Future<void> initialize() async {
    await clearViewerFiles().catchError((Object _) {});
  }

  int _viewerGeneration = 0;
  Future<void> clearViewerFiles() async {
    _viewerGeneration++;
    final temp = await getApplicationCacheDirectory();
    await for (final f in temp.list(followLinks: false)) {
      if (f is Directory && p.basename(f.path).startsWith('resonchat-view-')) {
        await _discardStage(f);
      }
    }
  }

  /// Inspect only encrypted attachments directly inside the private directory.
  Future<int?> storedSize(String path) async {
    final name = p.basename(path);
    if ((!name.startsWith('rc1_') && !name.startsWith('rc2_')) ||
        p.normalize(path) != path ||
        p.dirname(path) != (await _mediaDir()).path ||
        await FileSystemEntity.isLink(path)) {
      return null;
    }
    final stat = await File(path).stat();
    return stat.type == FileSystemEntityType.file ? stat.size : null;
  }

  Future<void> removeStoredFile(String path) async {
    if (await storedSize(path) != null) await File(path).delete();
  }

  bool existsSync(String path) => path.isNotEmpty && File(path).existsSync();

  /// Removes a private cache file. Ignores missing paths and non-owned files.
  Future<void> deletePath(String path) async {
    if (path.isEmpty || path.startsWith('mem://')) return;
    try {
      final root = await _mediaDir();
      final normalized = p.normalize(path);
      // Only unlink files under our private media tree (never user Downloads).
      if (p.dirname(normalized) != root.path) return;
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
    final session = Vault.instance.session;
    final suggested = _safeName(preferredName ?? p.basename(sourcePath));
    final String? chosen = Platform.isMacOS
        ? await macSaveDestination(suggested)
        : null;
    Vault.instance.checkSession(session);
    if (chosen == sourcePath) return sourcePath;
    final staged = await _stageFile(suggested, openRead(sourcePath));
    try {
      if (chosen != null) {
        // NSSavePanel grants access only to the selected path.
        Vault.instance.checkSession(session);
        await staged.copy(chosen);
        return chosen;
      }
      final dir = await _publicDir(mime);
      await dir.create(recursive: true);
      final dest = File(p.join(dir.path, _uniquePublicName(dir, suggested)));
      await dest.create(exclusive: true);
      try {
        Vault.instance.checkSession(session);
        await staged.copy(dest.path);
        return dest.path;
      } catch (_) {
        if (await dest.exists()) await dest.delete();
        rethrow;
      }
    } finally {
      await _discardStage(staged.parent);
    }
  }

  Future<Directory> _mediaDir() async {
    final root = await _support();
    final dir = Directory(p.join(root.path, 'media'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> _publicDir(String? mime) async {
    Directory? downloads;
    try {
      downloads = await getDownloadsDirectory();
    } on UnsupportedError {
      // Use the documents folder when the platform exposes no downloads API.
    }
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
