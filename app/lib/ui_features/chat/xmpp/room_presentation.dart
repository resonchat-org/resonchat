// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/occupant_nick.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar.dart';
import 'package:resonchat/ui_features/chat/actions/group_read_sheet.dart';
import 'package:resonchat/ui_features/chat/room_presentation.dart';
import 'package:resonchat/ui_features/room/invite_member_sheet.dart';
import 'package:resonchat/ui_features/room/member_list.dart';
import 'package:resonchat/ui_features/room/xmpp/member_actions.dart';
import 'package:resonchat/ui_features/room/xmpp/occupant_grid.dart';

class XmppRoomPresentation implements RoomPresentation {
  XmppRoomPresentation(this.chatKey, this.room)
    : self = resolveChatKey(chatKey).session.account.userId;
  final String chatKey;
  final GroupChat room;
  final String self;
  @override
  String get id => room.roomJid;
  @override
  String? get subject => room.subject;
  // A new presentation arrives with each roster snapshot. Defer sorting until
  // the panel is visible and reuse the order while the conversation rebuilds.
  late final _roster = groupOccupantsForRoster(room.occupants);

  @override
  RoomInvite? get invite => xmppRoomInvite(chatKey, room);
  @override
  Widget memberList(MemberSelection onSelected) => _Occupants(this, onSelected);
  @override
  Iterable<String> get memberNames =>
      room.occupants.map((member) => member.nick);

  @override
  MemberIdentity? memberIdentity(String sender) {
    final nick = occupantNick(sender);
    return nick == null
        ? null
        : (
            address: nick,
            name: nick,
            avatar: () => XmppOccupantAvatar(
              chatKey: chatKey,
              nick: nick,
              realJid: occupantRealJid(room, nick),
            ),
          );
  }

  @override
  String subtitle(AppLocalizations l10n) {
    final online = room.onlineOccupantCount;
    if (!room.canSeeMemberJids) {
      return l10n.membersOnlineCount(online);
    }
    return l10n.membersAndOnlineCount(room.affiliatedMemberCount, online);
  }

  late final _readMembers = groupReadMembers(
    occupants: room.occupants,
    selfNick: room.nick,
    selfBareJid: self,
  );

  @override
  ReadSummary readSummary(BuildContext context, Set<String> readers) =>
      groupReadSummary(
        context,
        members: _readMembers,
        readers: readers,
        grid: (people) => OccupantGrid(chatKey: chatKey, occupants: people),
      );

  @override
  Future<MemberAction?> memberActions(
    BuildContext context,
    WidgetRef ref,
    String nick,
  ) async {
    if (nick == room.nick) return null;
    // Prefer live occupant; if they fully left (no offline stub), treat as
    // offline with unknown affiliation — no fabricated privileges.
    final occupant =
        occupantByNick(room, nick) ??
        Occupant(nick: nick, affiliation: 'none', role: 'none');
    final xmpp = resolveChatKey(chatKey).session.xmpp;

    final nav = await runOccupantActions(
      context: context,
      ref: ref,
      chatKey: chatKey,
      room: room,
      occupant: occupant,
      xmpp: xmpp,
    );

    return nav == null
        ? null
        : (
            directChatId: nav.privateChatJid,
            privateRecipient: nav.privateRecipient,
          );
  }
}

String? occupantRealJid(GroupChat? room, String nick) {
  if (room == null) return null;
  for (final o in room.occupants) {
    if (o.nick == nick) {
      final jid = o.realJid?.trim();
      if (jid != null && jid.isNotEmpty) return jid;
      return null;
    }
  }
  return null;
}

class _Occupants extends StatelessWidget {
  const _Occupants(this.presentation, this.onSelected);
  final XmppRoomPresentation presentation;
  final MemberSelection onSelected;
  @override
  Widget build(BuildContext context) {
    return MemberList<Occupant>(
      groups: {
        for (final entry in presentation._roster.entries)
          mucGroupLabel(context.l10n, entry.key): entry.value,
      },
      matches: (member, query) => member.nick.toLowerCase().contains(query),
      tile: (context, member) {
        final self = member.nick == presentation.room.nick;

        final jid = member.realJid?.trim();
        return MemberRow(
          name: member.nick,
          address: jid == null || jid.isEmpty
              ? '${presentation.id}/${member.nick}'
              : jid,
          avatarBuilder: (radius) => XmppOccupantAvatar(
            chatKey: presentation.chatKey,
            nick: member.nick,
            realJid: member.realJid,
            radius: radius,
            showPresence: true,
            presence: member.presenceForDot,
          ),
          onSelected: self ? null : () => onSelected(context, member.nick),
        );
      },
    );
  }
}
