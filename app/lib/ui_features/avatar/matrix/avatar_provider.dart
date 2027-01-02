// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show setEquals;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/matrix/avatar.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/avatar/room_avatar_members.dart';

final _ignoredMembersProvider = StreamProvider.autoDispose
    .family<Set<String>, MatrixSession>(
      (ref, session) => session.rooms
          .watchRooms(() => session.blocks.users.toSet())
          .distinct(setEquals),
    );

final matrixRoomAvatarMembersProvider = Provider.autoDispose
    .family<List<mx.User>, ChatRef>((ref, chat) {
      final session = ref.watch(accountSessionProvider(chat.accountId));
      if (session is! MatrixSession) return const [];
      final ignored = ref.watch(_ignoredMembersProvider(session)).value;
      if (ignored == null) return const [];
      // Invalidate only for this room's membership events. Typing, receipts
      // and messages in unrelated rooms must not rescan a large member list.
      final updates = session.client.onRoomState.stream.listen((event) {
        if (event.roomId == chat.conversationId &&
            event.state.type == mx.EventTypes.RoomMember) {
          ref.invalidateSelf();
        }
      });
      ref.onDispose(updates.cancel);
      final room = session.room(chat.conversationId);
      if (room == null ||
          room.isSpace ||
          room.membership != mx.Membership.join) {
        return const [];
      }
      final members = room
          .getParticipants(const [mx.Membership.join])
          .where((user) => !ignored.contains(user.id));
      return roomAvatarMembers(room.id, members, (user) => user.id);
    });

/// Room members can have different photos in different rooms. Share the
/// thumbnail by MXC URI, without looking up the member's global profile.
final matrixThumbnailProvider = FutureProvider.autoDispose
    .family<Uint8List?, ({MatrixSession session, Uri uri})>(
      (ref, key) => matrixThumbnail(key.session, key.uri),
    );

Uint8List? watchMatrixThumbnail(
  WidgetRef ref,
  MatrixSession session,
  Uri? uri,
) => uri == null
    ? null
    : ref.watch(matrixThumbnailProvider((session: session, uri: uri))).value;

final matrixRoomAvatarProvider = StreamProvider.autoDispose
    .family<Uint8List?, ChatRef>((ref, chat) {
      final session = ref.watch(accountSessionProvider(chat.accountId));
      if (session is! MatrixSession) return Stream.value(null);
      return session.rooms
          .watchRooms(
            () => matrixConversationAvatar(
              session.room(chat.conversationId),
              requestMissing: true,
            ),
          )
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
          : await session.store.db.cacheDao.cachedAvatar(uri.toString());
      if (cached != null) yield cached.bytes;
      final profile = await client.getUserProfile(key.userId);
      if (cached != null && profile.avatarUrl == uri) return;
      yield await matrixThumbnail(session, profile.avatarUrl);
    });
