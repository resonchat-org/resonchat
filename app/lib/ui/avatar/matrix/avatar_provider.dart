// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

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
          .asyncMap((uri) => matrixThumbnail(session.client, uri));
    });

final matrixUserAvatarProvider = FutureProvider.autoDispose
    .family<Uint8List?, ({String accountId, String userId})>((ref, key) async {
      final session = ref.watch(accountSessionProvider(key.accountId));
      if (session is! MatrixSession) return null;
      final profile = await session.client.getUserProfile(key.userId);
      return matrixThumbnail(session.client, profile.avatarUrl);
    });
