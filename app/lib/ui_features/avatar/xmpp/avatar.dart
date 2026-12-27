// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar_provider.dart';

/// Prefer the member's own avatar when visible. In anonymous rooms only the
/// full occupant address can identify the member's vCard.
class XmppOccupantAvatar extends StatelessWidget {
  const XmppOccupantAvatar({
    super.key,
    required this.chatKey,
    required this.nick,
    this.realJid,
    this.radius = 18,
    this.showPresence = false,
    this.presence,
  });

  final String chatKey;
  final String nick;
  final String? realJid;
  final double radius;
  final bool showPresence;
  final PresenceShow? presence;

  @override
  Widget build(BuildContext context) {
    final chat = ChatRef.tryParse(chatKey)!;
    return ContactAvatar(
      accountId: chat.accountId,
      jid: occupantAvatarJid(chat.conversationId, nick, realJid),
      title: nick,
      radius: radius,
      showPresence: showPresence,
      presence: presence,
    );
  }
}
