// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

/// The SDK falls back to the m.direct user even after a DM becomes a group.
Uri? matrixConversationAvatar(mx.Room? room, {bool requestMissing = false}) {
  if (room == null) return null;
  final url = room.getState(mx.EventTypes.RoomAvatar)?.content['url'];
  if (url is String && url.isNotEmpty) return Uri.tryParse(url);
  final peer = matrixDisplayPeer(room);
  if (peer == null) return null;
  // Only a visible chat may start a request for a lazy-loaded member.
  final member = requestMissing
      ? room.unsafeGetUserFromMemoryOrFallback(peer)
      : room.getState(mx.EventTypes.RoomMember, peer)?.asUser(room);
  return member?.avatarUrl;
}

Future<Uint8List?> matrixThumbnail(
  MatrixSession session,
  Uri? uri, {
  bool cacheOnly = false,
}) async {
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
  if (cacheOnly || cached != null) return cached?.bytes;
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
