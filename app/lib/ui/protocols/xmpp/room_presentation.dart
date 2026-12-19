// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/roster/avatar.dart';
import 'package:resonchat/ui/chat/room_presentation.dart';
import 'package:resonchat/ui/contact_avatar.dart';
import 'package:resonchat/ui/room/occupant_actions.dart';
import 'package:resonchat/ui/room/occupant_matrix.dart';
import 'package:resonchat/ui/theme.dart';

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
  @override
  Iterable<String> get memberNames =>
      room.occupants.map((member) => member.nick);

  @override
  String subtitle(AppLocalizations l10n) {
    final online = room.onlineOccupantCount;
    if (!room.canSeeMemberJids) {
      return l10n.membersOnlineCount(online);
    }
    return l10n.membersAndOnlineCount(room.affiliatedMemberCount, online);
  }

  @override
  Widget avatar(String name, String sender) => _BubbleOccupantAvatar(
    nick: name,
    colorKey: sender,
    realJid: occupantRealJid(room, name),
    roomJid: id,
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
            roomJid: id,
            read: split.read,
            unread: split.unread,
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
    final caps = await xmpp.roomSelfCapabilities(room.roomJid);
    if (!context.mounted) return null;
    final nav = await runOccupantActions(
      context: context,
      ref: ref,
      chatKey: chatKey,
      room: room,
      occupant: occupant,
      caps: caps,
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

/// Avatar beside a group bubble.
///
/// Real bare JID → PEP; otherwise `room/nick` → occupant vCard (Gajim
/// GroupchatParticipant). [contactAvatarProvider] must not bare occupant JIDs.
class _BubbleOccupantAvatar extends StatelessWidget {
  const _BubbleOccupantAvatar({
    required this.nick,
    required this.colorKey,
    this.realJid,
    this.roomJid,
  });

  final String nick;
  final String colorKey;
  final String? realJid;
  final String? roomJid;

  static const double radius = 18;

  @override
  Widget build(BuildContext context) {
    final real = realJid?.trim();
    if (real != null && real.isNotEmpty) {
      return ContactAvatar(jid: real, title: nick, radius: radius);
    }
    final room = roomJid?.trim();
    if (room != null && room.isNotEmpty) {
      return ContactAvatar(jid: '$room/$nick', title: nick, radius: radius);
    }
    final tg = context.appColors;
    final colour = tintFor(colorKey, tg.accent);
    return CircleAvatar(
      radius: radius,
      backgroundColor: avatarFill(colour),
      child: Text(
        avatarInitial(nick, colorKey),
        style: TextStyle(
          color: colour,
          fontSize: radius * 0.8,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// Two matrices: who has read this message, and who has not.
Future<void> showGroupReadSheet(
  BuildContext context, {
  required String roomJid,
  required List<Occupant> read,
  required List<Occupant> unread,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) {
      final l10n = context.l10n;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _heading(context.appText.sectionHeader, l10n.messageReaders),
              OccupantMatrix(roomJid: roomJid, occupants: read),
              _heading(context.appText.sectionHeader, l10n.unread),
              OccupantMatrix(roomJid: roomJid, occupants: unread),
            ],
          ),
        ),
      );
    },
  );
}

Widget _heading(TextStyle style, String label) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(8, 12, 16, 4),
    child: Text(label, style: style),
  );
}
