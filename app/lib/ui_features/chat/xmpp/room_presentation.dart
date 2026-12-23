// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar.dart';
import 'package:resonchat/ui_features/chat/chat_nicks.dart';
import 'package:resonchat/ui_features/chat/group_read_sheet.dart';
import 'package:resonchat/ui_features/chat/room_presentation.dart';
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
  Widget memberList(MemberSelection onSelected) => _Occupants(this, onSelected);
  @override
  Iterable<String> get memberNames =>
      room.occupants.map((member) => member.nick);

  @override
  ({String address, String name})? memberIdentity(String sender) {
    final nick = occupantNick(sender);
    return nick == null ? null : (address: nick, name: nick);
  }

  @override
  String subtitle(AppLocalizations l10n) {
    final online = room.onlineOccupantCount;
    if (!room.canSeeMemberJids) {
      return l10n.membersOnlineCount(online);
    }
    return l10n.membersAndOnlineCount(room.affiliatedMemberCount, online);
  }

  @override
  Widget avatar(String name, String sender) => XmppOccupantAvatar(
    chatKey: chatKey,
    nick: name,
    realJid: occupantRealJid(room, name),
  );

  @override
  ReadSummary readSummary(BuildContext context, Set<String> readers) {
    final split = splitGroupReads(
      occupants: room.occupants,
      selfNick: room.nick,
      selfBareJid: self,
      readJids: readers,
    );
    final count = split.read.length + split.unread.length;
    return (
      fraction: count == 0 ? 0.0 : split.read.length / count,
      showDetails: () {
        unawaited(
          showGroupReadSheet(
            context,
            read: OccupantGrid(chatKey: chatKey, occupants: split.read),
            unread: OccupantGrid(chatKey: chatKey, occupants: split.unread),
          ),
        );
      },
    );
  }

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
        : (directChatId: nav.privateChatJid, privateRecipient: nav.mucPmNick);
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

        return ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: XmppOccupantAvatar(
            chatKey: presentation.chatKey,
            nick: member.nick,
            realJid: member.realJid,
            radius: 16,
            showPresence: true,
            presence: member.presenceForDot,
          ),
          title: Text(
            member.nick,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: self ? Text(context.l10n.you) : null,
          onTap: self ? null : () => onSelected(context, member.nick),
        );
      },
    );
  }
}
