// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/persistence/chat_background_stub.dart'
    if (dart.library.io) 'package:resonchat/persistence/chat_background_io.dart'
    if (dart.library.js_interop) 'package:resonchat/persistence/chat_background_web.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/security/vault.dart';

/// Keep the original name and encryption purpose for legacy conversation IDs.
Future<String> _name(String key) async {
  final name = await Vault.instance.derive('background-name/$key');
  try {
    final digest = await Sha256().hash(await name.extractBytes());
    return base64UrlEncode(digest.bytes);
  } finally {
    name.destroy();
  }
}

Future<Uint8List?> readChatBackground(String key) async {
  try {
    // Leave space for the vault envelope, but reject oversized files before IO.
    final sealed = await readBackgroundFile(
      await _name(key),
      kBackgroundMaxBytes + 1024,
    );
    if (sealed == null) return null;
    final bytes = await Vault.instance.open('background/$key', sealed);
    if (bytes.isEmpty || bytes.length > kBackgroundMaxBytes) return null;
    return Uint8List.fromList(bytes);
  } catch (_) {
    return null;
  }
}

Future<void> writeChatBackground(String key, WallpaperImage image) async {
  final name = await _name(key);
  final sealed = await Vault.instance.seal('background/$key', image.bytes);
  await writeBackgroundFile(name, Uint8List.fromList(sealed));
}

Future<void> deleteChatBackground(String key) async {
  try {
    await deleteBackgroundFile(await _name(key));
  } catch (_) {
    // Cleanup is best effort; never roll back an already committed pointer.
  }
}
