// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/protocols/matrix/session.dart';

Future<Uint8List?> matrixThumbnail(MatrixSession session, Uri? uri) async {
  if (uri == null ||
      uri.scheme != 'mxc' ||
      uri.host.isEmpty ||
      uri.pathSegments.length != 1) {
    return null;
  }
  // MXC content is immutable. Rooms, profiles and messages share one copy.
  final db = session.store.db;
  final key = uri.toString();
  final cached = await db.cacheDao.cachedAvatar(key);
  if (cached != null) return cached.bytes;
  try {
    final bytes = (await session.client.getContentThumbnail(
      uri.authority,
      uri.pathSegments.single,
      avatarThumbnailSide,
      avatarThumbnailSide,
    )).data;
    return await cacheAvatar(db, key, key, bytes);
  } catch (_) {
    return null;
  }
}
