// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Avatar grid used by the room profile and by the group read sheet.
// One cell is a nick under a presence avatar; the cells wrap to fit.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar.dart';
import 'package:resonchat/ui_features/room/member_grid.dart';

class OccupantGrid extends StatelessWidget {
  const OccupantGrid({
    super.key,
    required this.chatKey,
    required this.occupants,
    this.selfNick,
    this.onSelected,
  });

  final String chatKey;
  final List<Occupant> occupants;

  /// Nick of this account. That cell is drawn bolder and is not tappable.
  final String? selfNick;

  final void Function(BuildContext, Occupant)? onSelected;

  @override
  Widget build(BuildContext context) {
    if (occupants.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.start,
      children: [
        for (final occupant in occupants)
          Builder(
            builder: (anchor) => MemberGridCell(
              name: occupant.nick,
              self: occupant.nick == selfNick,
              onSelected: onSelected == null
                  ? null
                  : () => onSelected!(anchor, occupant),
              avatar: XmppOccupantAvatar(
                chatKey: chatKey,
                nick: occupant.nick,
                realJid: occupant.realJid,
                radius: MemberGridCell.radius,
                showPresence: true,
                presence: occupant.presenceForDot,
              ),
            ),
          ),
      ],
    );
  }
}

/// Gajim roster section titles (`get_uf_affiliation` / `get_uf_role` plural).
String mucGroupLabel(AppLocalizations l10n, String key) {
  switch (key) {
    case 'owner':
      return l10n.roomOwners;
    case 'admin':
      return l10n.roomAdmins;
    case 'moderator':
      return l10n.roomModerators;
    case 'participant':
      return l10n.roomParticipants;
    case 'visitor':
      return l10n.roomVisitors;
    default:
      return key;
  }
}
