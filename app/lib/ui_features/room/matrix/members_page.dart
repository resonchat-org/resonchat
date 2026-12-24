// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/local_cache.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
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
  static final _cache = Expando<SessionCache<bool, bool>>();
  late final _force =
      !widget.compact ||
      filter.contains(mx.Membership.knock) ||
      filter.contains(mx.Membership.ban);
  late final _load = (_cache[widget.room] ??= SessionCache()).read(
    _force,
    () async {
      await widget.room.requestParticipants(filter, true, true, _force);
      return true;
    },
  );
  late final _states = widget.session.client.onRoomState.stream.where(
    (event) =>
        event.roomId == widget.room.id &&
        event.state.type == mx.EventTypes.RoomMember,
  );
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final body = FutureBuilder(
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
                    ? Text(l10n.matrixActionFailed)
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
              groups: groups,
              matches: (u, query) =>
                  u.id.toLowerCase().contains(query) ||
                  u.calcDisplayname().toLowerCase().contains(query),
              tile: (context, member) {
                final self = member.id == widget.session.client.userID;
                final compact = widget.compact;
                return ListTile(
                  dense: compact ? true : null,
                  contentPadding: compact
                      ? const EdgeInsets.symmetric(horizontal: 12)
                      : null,
                  leading: MatrixAvatar(
                    widget.session,
                    member.avatarUrl,
                    radius: compact ? 16 : 20,
                  ),
                  title: Text(
                    member.calcDisplayname(),
                    maxLines: compact ? 1 : null,
                    overflow: compact ? TextOverflow.ellipsis : null,
                  ),
                  subtitle: Text(
                    member.id,
                    maxLines: compact ? 1 : null,
                    overflow: compact ? TextOverflow.ellipsis : null,
                  ),
                  trailing: self
                      ? Text(l10n.you)
                      : !compact && member.membership == mx.Membership.join
                      ? Text(member.powerLevel.level.toString())
                      : null,
                  onTap: self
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
                        },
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
