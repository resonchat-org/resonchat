// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/avatar/presence_status_dot.dart';
import 'package:resonchat/ui_features/room/matrix/member_actions.dart';
import 'package:resonchat/ui_features/room/member_list.dart';

class MatrixMembers extends StatefulWidget {
  const MatrixMembers(
    this.session,
    this.room, {
    super.key,
    this.embedded = false,
    this.compact = false,
  });
  final bool embedded;
  final bool compact;
  final MatrixSession session;
  final mx.Room room;
  @override
  State<MatrixMembers> createState() => _MatrixMembersState();
}

class _MatrixMembersState extends State<MatrixMembers> {
  List<mx.Membership> get filter => [
    mx.Membership.join,
    mx.Membership.invite,
    if (widget.room.canInvite || widget.room.canKick) mx.Membership.knock,
    if (widget.room.canBan) mx.Membership.ban,
  ];

  // requestParticipants loads stored users into room state before its
  // network request completes. Show those users even if the request fails.
  static final _cache =
      Expando<SessionCache<({bool force, bool knock, bool ban}), bool>>();
  late Future<bool> _load;
  late Stream<void> _states;

  @override
  void initState() {
    super.initState();
    _bindRoom();
  }

  @override
  void didUpdateWidget(MatrixMembers oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.room, widget.room) ||
        !identical(oldWidget.session, widget.session) ||
        oldWidget.compact != widget.compact) {
      _bindRoom();
    }
  }

  void _bindRoom() {
    final room = widget.room;
    final memberships = filter;
    final knock = memberships.contains(mx.Membership.knock);
    final ban = memberships.contains(mx.Membership.ban);
    final force = !widget.compact || knock || ban;
    _load = (_cache[room] ??= SessionCache()).read(
      (force: force, knock: knock, ban: ban),
      () async {
        await room.requestParticipants(memberships, true, true, force);
        return true;
      },
    );
    _states = widget.session.client.onRoomState.stream.where(
      (event) =>
          event.roomId == room.id &&
          event.state.type == mx.EventTypes.RoomMember,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final body = FutureBuilder(
      key: ObjectKey(widget.room),
      future: _load,
      builder: (context, snapshot) {
        return StreamBuilder<void>(
          stream: snapshot.connectionState == ConnectionState.done
              ? widget.session.roomChanges
              : _states,
          builder: (context, _) {
            final participants = widget.room.getParticipants(filter);
            if (!snapshot.hasData && participants.isEmpty) {
              return Center(
                child: snapshot.hasError
                    ? Text(
                        describeRoomError(
                          l10n,
                          snapshot.error,
                          l10n.matrixActionFailed,
                        ),
                      )
                    : const CircularProgressIndicator(),
              );
            }
            final groups = <String, List<mx.User>>{
              l10n.joinRequest: [],
              l10n.roomOwners: [],
              l10n.roomAdmins: [],
              l10n.roomModerators: [],
              l10n.roomParticipants: [],
              l10n.matrixInvited: [],
              l10n.matrixBanned: [],
            };
            for (final user in participants) {
              final group = switch (user.membership) {
                mx.Membership.knock => l10n.joinRequest,
                mx.Membership.invite => l10n.matrixInvited,
                mx.Membership.ban => l10n.matrixBanned,
                _ => switch (user.powerLevel.role) {
                  mx.PowerLevelRole.owner => l10n.roomOwners,
                  mx.PowerLevelRole.admin => l10n.roomAdmins,
                  mx.PowerLevelRole.moderator => l10n.roomModerators,
                  mx.PowerLevelRole.user => l10n.roomParticipants,
                },
              };
              groups[group]!.add(user);
            }
            return MemberList<mx.User>(
              grid: !widget.compact,
              groups: groups,
              matches: (u, query) =>
                  u.id.toLowerCase().contains(query) ||
                  u.calcDisplayname().toLowerCase().contains(query),
              tile: (context, member) {
                final self = member.id == widget.session.client.userID;
                final name = member.calcDisplayname();
                final select = self
                    ? null
                    : () async {
                        final chat = await matrixMemberActions(
                          context,
                          widget.session,
                          member,
                        );
                        if (chat != null && context.mounted) {
                          openChat(
                            context,
                            widget.session.rooms.refFor(chat).key,
                          );
                        }
                      };
                return MemberRow(
                  grid: !widget.compact,
                  avatarBuilder: (radius) =>
                      _MemberAvatar(widget.session, member, name, radius),
                  name: name,
                  address: member.id,
                  onSelected: select,
                );
              },
            );
          },
        );
      },
    );
    if (widget.compact) return body;
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: Text(l10n.members)),
      body: body,
    );
  }
}

class _MemberAvatar extends ConsumerWidget {
  const _MemberAvatar(this.session, this.member, this.name, this.radius);
  final MatrixSession session;
  final mx.User member;
  final String name;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final avatar = MatrixAvatar(
      session,
      member.avatarUrl,
      address: member.id,
      title: name,
      radius: radius,
    );
    if (member.membership != mx.Membership.join) return avatar;
    final presence = ref
        .watch(
          matrixMemberPresenceProvider((session: session, userId: member.id)),
        )
        .value;
    return avatarWithPresence(avatar, radius, presence?.show);
  }
}
