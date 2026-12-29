// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:resonchat/media/image.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/security/vault.dart';

Future<Directory> _backgroundsDir() async {
  final root = await getApplicationSupportDirectory();
  final dir = Directory(p.join(root.path, 'backgrounds'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<String> _chatBackgroundPath(String chatJid) async {
  final dir = await _backgroundsDir();
  final name = await Vault.instance.derive('background-name/$chatJid');
  try {
    final digest = await Sha256().hash(await name.extractBytes());
    return p.join(dir.path, base64UrlEncode(digest.bytes));
  } finally {
    name.destroy();
  }
}

/// Path of an existing custom background, or null.
Future<String?> resolveChatBackground(String chatJid) async {
  final path = await _chatBackgroundPath(chatJid);
  if (await File(path).exists()) return path;
  return null;
}

/// PNG bytes of an existing custom background, or null.
Future<Uint8List?> readChatBackground(String chatJid) async {
  final path = await resolveChatBackground(chatJid);
  if (path == null) return null;
  try {
    return Uint8List.fromList(
      await Vault.instance.open(
        'background/$chatJid',
        await File(path).readAsBytes(),
      ),
    );
  } catch (_) {
    return null;
  }
}

/// Decode / downscale [raw] and write as PNG. Returns the path, or null.
Future<String?> saveChatBackground(String chatJid, Uint8List raw) async {
  final prepared = await resizedPng(raw, maxSide: kBackgroundMaxSide);
  if (prepared == null || prepared.isEmpty) return null;
  final path = await _chatBackgroundPath(chatJid);
  final sealed = await Vault.instance.seal('background/$chatJid', prepared);
  await File(path).writeAsBytes(sealed, flush: true);
  return path;
}

Future<void> deleteChatBackground(String chatJid) async {
  try {
    final path = await _chatBackgroundPath(chatJid);
    final file = File(path);
    if (await file.exists()) await file.delete();
  } catch (_) {}
}
