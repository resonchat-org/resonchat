// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui/avatar/matrix/avatar.dart';
import 'package:resonchat/ui/home/open_chat.dart';
import 'package:resonchat/ui/room/matrix/member_actions.dart';

class MatrixMembers extends StatefulWidget {
  const MatrixMembers(this.session, this.room, {super.key});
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
  late final _load = widget.room.requestParticipants(filter, true, true, true);
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.members)),
      body: FutureBuilder(
        future: _load,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text(l10n.matrixActionFailed));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: SearchBar(
                  leading: const Icon(Icons.search),
                  onChanged: (text) =>
                      setState(() => query = text.trim().toLowerCase()),
                ),
              ),
              Expanded(
                child: StreamBuilder(
                  stream: widget.session.roomChanges,
                  builder: (context, _) {
                    final users = widget.room
                        .getParticipants(filter)
                        .where(
                          (u) =>
                              u.id.toLowerCase().contains(query) ||
                              u.calcDisplayname().toLowerCase().contains(query),
                        )
                        .toList();
                    return ListView.builder(
                      itemCount: users.length,
                      itemBuilder: (context, index) {
                        final member = users[index];
                        return ListTile(
                          leading: MatrixAvatar(
                            widget.session.client,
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
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
