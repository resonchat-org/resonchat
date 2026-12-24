// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:cryptography/cryptography.dart';

/// Which send path a sticker link belongs to.
///
/// Plaintext uploads are `https://`. OMEMO and PQ uploads are `aesgcm://`.
/// A link from one mode is never reused for another.
enum StickerSendKind { plain, omemo, pq, matrix, matrixEncrypted }

/// How long a stored upload stays sendable before it is uploaded again.
const Duration stickerLinkMaxAge = Duration(days: 30);

/// True when [url] was stored for [kind] and is still inside [stickerLinkMaxAge].
///
/// An empty URL is none: nothing has been uploaded for this mode yet. A link
/// whose scheme belongs to a different mode is also unused, so a plaintext
/// `https://` URL cannot be sent as an encrypted sticker.
bool stickerLinkUsable({
  required String url,
  required DateTime? uploadedAt,
  required StickerSendKind kind,
  required DateTime now,
}) {
  final trimmed = url.trim();
  if (trimmed.isEmpty || uploadedAt == null) return false;
  final schemeOk = switch (kind) {
    StickerSendKind.matrix ||
    StickerSendKind.matrixEncrypted => trimmed.startsWith('mxc://'),
    StickerSendKind.plain => trimmed.startsWith('https://'),
    StickerSendKind.omemo ||
    StickerSendKind.pq => trimmed.startsWith('aesgcm://'),
  };
  if (!schemeOk) return false;
  final age = now.difference(uploadedAt);
  if (age.isNegative) return true;
  return age <= stickerLinkMaxAge;
}

/// SHA-256 of the image bytes, lowercase hex.
///
/// Two stickers are the same picture when this matches. Mime and file name
/// are not part of the hash.
Future<String> stickerContentHash(List<int> bytes) async {
  final digest = await Sha256().hash(bytes);
  return stickerHashHex(digest.bytes);
}

String stickerHashHex(List<int> bytes) {
  final out = StringBuffer();
  for (final b in bytes) {
    out.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return out.toString();
}
