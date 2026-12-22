// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/services.dart';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:resonchat/platform/save_destination.dart';

const migrationPickerOptions = WebOptions();

Future<void> _write(File file, Stream<Uint8List> bytes) async {
  final sink = await file.open(mode: FileMode.write);
  try {
    await for (final chunk in bytes) {
      await sink.writeFrom(chunk);
    }
    await sink.flush();
  } finally {
    await sink.close();
  }
}

Future<bool> saveMigrationFile(
  String name,
  String title,
  Stream<Uint8List> bytes,
  Future<bool> Function() confirmDownload,
) async {
  if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
    // Only ciphertext lands in the sandbox. The platform picker copies it
    // directly to its destination without a byte array on the method channel.
    final dir = await (await getTemporaryDirectory()).createTemp('migration-');
    try {
      final file = File(p.join(dir.path, name));
      await _write(file, bytes);
      if (Platform.isMacOS) {
        try {
          final dest = await macSaveDestination(name);
          await file.copy(dest);
          return true;
        } on SaveCancelled {
          return false;
        }
      }
      return await const MethodChannel('org.resonchat.resonchat/migration')
              .invokeMethod<bool>('save', file.path) ??
          false;
    } finally {
      await dir.delete(recursive: true);
    }
  }
  final dir = await FilePicker.pickDirectory(dialogTitle: title);
  if (dir == null) return false;
  final dest = p.join(dir.toFilePath(), name);
  if (await File(dest).exists()) {
    throw const FileSystemException('Destination exists');
  }
  final tmp = File('$dest.partial');
  await tmp.create(exclusive: true);
  try {
    await _write(tmp, bytes);
    await tmp.rename(dest);
    return true;
  } catch (_) {
    if (await tmp.exists()) await tmp.delete();
    rethrow;
  }
}

Stream<List<int>> inflateMigration(Stream<Uint8List> bytes) =>
    gzip.decoder.bind(bytes);

Future<({Stream<Uint8List> Function() read, Future<void> Function() delete})>
stageMigration(Stream<Uint8List> bytes) async {
  final dir = await Directory.systemTemp.createTemp('migration-');
  final file = File(p.join(dir.path, 'data'));
  Future<void> clean() async {
    await dir.delete(recursive: true);
  }

  try {
    await _write(file, bytes);
    return (read: () => file.openRead().map(Uint8List.fromList), delete: clean);
  } catch (_) {
    await clean();
    rethrow;
  }
}
