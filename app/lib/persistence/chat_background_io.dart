// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Native side of Conversations/monocles `ChatBackgroundHelper`:
// `{supportDir}/backgrounds/bg_<jid>.png`.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:resonchat/media/image.dart';
import 'package:resonchat/persistence/constants.dart';

Future<Directory> _backgroundsDir() async {
  final root = await getApplicationSupportDirectory();
  final dir = Directory(p.join(root.path, 'backgrounds'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

String _safeKey(String chatJid) =>
    chatJid.replaceAll(RegExp(r'[^A-Za-z0-9._@-]'), '_');

/// Absolute path for this chat's custom background (file may be absent).
Future<String> _chatBackgroundPath(String chatJid) async {
  final dir = await _backgroundsDir();
  return p.join(dir.path, 'bg_${_safeKey(chatJid)}.png');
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
    return await File(path).readAsBytes();
  } catch (_) {
    return null;
  }
}

/// Decode / downscale [raw] and write as PNG. Returns the path, or null.
Future<String?> saveChatBackground(String chatJid, Uint8List raw) async {
  final prepared = await resizedPng(raw, maxSide: kBackgroundMaxSide);
  if (prepared == null || prepared.isEmpty) return null;
  final path = await _chatBackgroundPath(chatJid);
  await File(path).writeAsBytes(prepared, flush: true);
  return path;
}

Future<void> deleteChatBackground(String chatJid) async {
  try {
    final path = await _chatBackgroundPath(chatJid);
    final file = File(path);
    if (await file.exists()) await file.delete();
  } catch (_) {}
}
