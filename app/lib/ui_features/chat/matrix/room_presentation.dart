// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/chat/group_read_sheet.dart';
import 'package:resonchat/ui_features/chat/room_presentation.dart';
import 'package:resonchat/ui_features/room/matrix/member_actions.dart';
import 'package:resonchat/ui_features/room/matrix/members_page.dart';

class MatrixRoomPresentation implements RoomPresentation {
  MatrixRoomPresentation(this.session, this.room);
  final MatrixSession session;
  final mx.Room room;
  @override
  String get id => room.id;
  @override
  String get subject => room.topic;
  @override
  Widget memberList(MemberSelection onSelected) =>
      MatrixMembers(session, room, compact: true);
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
    return url == null ? null : MatrixAvatar(session, url);
  }

  late final _members = room
      .getParticipants(const [mx.Membership.join])
      .where(
        (u) => u.id != session.account.userId && !session.blocks.contains(u.id),
      )
      .toList();
  @override
  ReadSummary readSummary(BuildContext context, Set<String> readers) {
    final count = _members.where((user) => readers.contains(user.id)).length;
    // Lazy-loaded members can be a subset of the room.
    final joined = (room.summary.mJoinedMemberCount ?? 0) - 1;
    final total = joined > _members.length ? joined : _members.length;
    Widget grid(bool read) => Wrap(
      children: [
        for (final user in _members)
          if (readers.contains(user.id) == read)
            SizedBox(
              width: 76,
              child: Column(
                children: [
                  CircleAvatar(
                    child:
                        avatar('', user.id) ?? const Icon(Icons.person_outline),
                  ),
                  Text(
                    user.calcDisplayname(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
      ],
    );
    return (
      fraction: total == 0 ? 0.0 : count / total,
      showDetails: () =>
          showGroupReadSheet(context, read: grid(true), unread: grid(false)),
    );
  }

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
