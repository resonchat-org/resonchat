// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/matrix/avatar.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';

final matrixRoomAvatarProvider = StreamProvider.autoDispose
    .family<Uint8List?, ChatRef>((ref, chat) {
      final session = ref.watch(accountSessionProvider(chat.accountId));
      if (session is! MatrixSession) return Stream.value(null);
      return session.rooms
          .watchRooms(() => session.room(chat.conversationId)?.avatar)
          .distinct()
          .asyncMap((uri) => matrixThumbnail(session, uri));
    });

final matrixUserAvatarProvider = StreamProvider.autoDispose
    .family<Uint8List?, ({String accountId, String userId})>((ref, key) async* {
      final session = ref.watch(accountSessionProvider(key.accountId));
      if (session is! MatrixSession) {
        yield null;
        return;
      }
      final client = session.client;
      final previous = await client.database.getUserProfile(
        mx.UserId(key.userId),
      );
      final uri = previous?.avatarUrl;
      final cached = uri == null
          ? null
          : await session.store.db.cachedAvatar(uri.toString());
      if (cached != null) yield cached.bytes;
      final profile = await client.getUserProfile(key.userId);
      if (cached != null && profile.avatarUrl == uri) return;
      yield await matrixThumbnail(session, profile.avatarUrl);
    });
