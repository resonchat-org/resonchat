// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/chat/actions/group_read_sheet.dart';
import 'package:resonchat/ui_features/chat/room_presentation.dart';
import 'package:resonchat/ui_features/room/invite_member_sheet.dart';
import 'package:resonchat/ui_features/room/matrix/member_actions.dart';
import 'package:resonchat/ui_features/room/matrix/members_page.dart';
import 'package:resonchat/ui_features/room/member_grid.dart';

class MatrixRoomPresentation implements RoomPresentation {
  MatrixRoomPresentation(this.session, this.room);
  final MatrixSession session;
  final mx.Room room;
  @override
  String get id => room.id;
  @override
  String get subject => room.topic;
  @override
  RoomInvite? get invite => matrixRoomInvite(session, room);
  @override
  Widget? memberList(MemberSelection onSelected) =>
      matrixRoomAudience(room).showMembers
      ? MatrixMembers(session, room, compact: true)
      : null;
  @override
  Iterable<String> get memberNames =>
      room.getParticipants().map((member) => member.id);
  @override
  MemberIdentity? memberIdentity(String sender) {
    final id = mx.UserId.tryParse(sender);
    if (id == null) return null;
    final user = room.unsafeGetUserFromMemoryOrFallback(id);
    final name = user.calcDisplayname();
    return (
      address: sender,
      name: name,
      avatar: () => MatrixAvatar(
        session,
        user.avatarUrl,
        address: sender,
        title: name,
        radius: 18,
      ),
    );
  }

  @override
  String subtitle(AppLocalizations l10n) =>
      room.topic.isNotEmpty && matrixDisplayPeer(room) != null
      ? room.topic
      : room.id;

  late final _roster = _readRoster();

  ({Map<String, mx.User> members, int? total}) _readRoster() {
    final members = <String, mx.User>{};
    var excluded = 1; // Our own account.
    for (final user in room.getParticipants(const [mx.Membership.join])) {
      if (user.id == session.account.userId) continue;
      if (session.blocks.contains(user.id)) {
        excluded++;
      } else {
        members[user.id] = user;
      }
    }
    final joined = room.summary.mJoinedMemberCount;
    return (members: members, total: joined == null ? null : joined - excluded);
  }

  @override
  ReadSummary readSummary(BuildContext context, Set<String> readers) {
    // Receipts can arrive before lazy-loaded membership. Never fetch profiles
    // while painting messages, or count a known departure as a current reader.
    final (:members, :total) = _roster;
    final missing = <mx.User>[];
    if (total == null || total > members.length) {
      for (final id in readers) {
        if (members.containsKey(id) ||
            id == session.account.userId ||
            session.blocks.contains(id) ||
            room.getState(mx.EventTypes.RoomMember, id) != null) {
          continue;
        }
        final userId = mx.UserId.tryParse(id);
        if (userId != null) missing.add(mx.User(userId, room: room));
      }
    }
    return groupReadSummary<mx.User>(
      context,
      members: members,
      extraReaders: missing,
      readers: readers,
      total: total,
      grid: (users) =>
          Wrap(children: [for (final user in users) _readCell(user)]),
    );
  }

  Widget _readCell(mx.User user) {
    final name = user.calcDisplayname();
    return MemberGridCell(
      name: name,
      avatar: MatrixAvatar(
        session,
        user.avatarUrl,
        address: user.id,
        title: name,
        radius: MemberGridCell.radius,
      ),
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
