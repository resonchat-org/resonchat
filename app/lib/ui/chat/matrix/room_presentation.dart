// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui/avatar/matrix/avatar.dart';
import 'package:resonchat/ui/chat/room_presentation.dart';
import 'package:resonchat/ui/room/matrix/member_actions.dart';

class MatrixRoomPresentation implements RoomPresentation {
  MatrixRoomPresentation(this.session, this.room);
  final MatrixSession session;
  final mx.Room room;
  @override
  String get id => room.id;
  @override
  String get subject => room.topic;
  @override
  Iterable<String> get memberNames =>
      room.getParticipants().map((member) => member.id);
  @override
  ({String address, String name})? memberIdentity(String sender) {
    final id = mx.UserId.tryParse(sender);
    if (id == null) return null;
    final user = room.unsafeGetUserFromMemoryOrFallback(id);
    return (address: sender, name: user.calcDisplayname());
  }

  @override
  String subtitle(AppLocalizations l10n) =>
      room.isDirectChat && room.topic.isNotEmpty ? room.topic : room.id;
  @override
  Widget? avatar(String name, String sender) {
    final id = mx.UserId.tryParse(sender);
    if (id == null) return null;
    final url = room.unsafeGetUserFromMemoryOrFallback(id).avatarUrl;
    return url == null ? null : MatrixAvatar(room.client, url);
  }

  @override
  ReadSummary readSummary(BuildContext context, Set<String> readers) =>
      (fraction: 0, showDetails: null);
  @override
  Future<MemberAction?> memberActions(
    BuildContext context,
    WidgetRef ref,
    String name,
  ) async {
    final other = mx.UserId.tryParse(name);
    if (other == null || other == room.client.userID) return null;
    final chat = await matrixMemberActions(
      context,
      session,
      room.unsafeGetUserFromMemoryOrFallback(other),
    );
    if (chat == null) return null;
    return (directChatId: chat, privateRecipient: null);
  }
}
