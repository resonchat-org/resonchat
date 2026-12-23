// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/list_search_field.dart';
import 'package:resonchat/ui_features/room/matrix/member_actions.dart';

class MatrixMembers extends StatefulWidget {
  const MatrixMembers(
    this.session,
    this.room, {
    super.key,
    this.embedded = false,
  });
  final bool embedded;
  final MatrixSession session;
  final mx.Room room;
  @override
  State<MatrixMembers> createState() => _MatrixMembersState();
}

class _MatrixMembersState extends State<MatrixMembers> {
  String query = '';
  List<mx.Membership> get filter => [
    mx.Membership.join,
    mx.Membership.invite,
    if (widget.room.canInvite || widget.room.canKick) mx.Membership.knock,
    if (widget.room.canBan) mx.Membership.ban,
  ];
  // requestParticipants loads stored users into room state before its
  // network request completes. Show those users even if the request fails.
  late final _load = widget.room.requestParticipants(filter, true, true, true);
  late final _states = widget.session.client.onRoomState.stream.where(
    (event) =>
        event.roomId == widget.room.id &&
        event.state.type == mx.EventTypes.RoomMember,
  );
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: Text(l10n.members)),
      body: FutureBuilder(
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
              final users = participants
                  .where(
                    (u) =>
                        u.id.toLowerCase().contains(query) ||
                        u.calcDisplayname().toLowerCase().contains(query),
                  )
                  .toList();
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: ListSearchField(
                      hint: MaterialLocalizations.of(context).searchFieldLabel,

                      onChanged: (text) =>
                          setState(() => query = text.trim().toLowerCase()),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: users.length,
                      itemBuilder: (context, index) {
                        final member = users[index];
                        return ListTile(
                          leading: MatrixAvatar(
                            widget.session,
                            member.avatarUrl,
                          ),
                          title: Text(member.calcDisplayname()),
                          subtitle: Text(member.id),
                          trailing: Text(switch (member.membership) {
                            mx.Membership.knock => l10n.joinRequest,
                            mx.Membership.ban => l10n.matrixBanned,
                            mx.Membership.invite => l10n.matrixInvited,
                            _ => member.powerLevel.level.toString(),
                          }),
                          onTap: member.id == widget.session.client.userID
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
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
