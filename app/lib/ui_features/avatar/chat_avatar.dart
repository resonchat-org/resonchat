// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/avatar/room_avatar.dart';

/// A conversation's photo can differ from a user's global photo. Matrix DMs
/// use room photos too, but only groups have a member mosaic.
class ChatAvatar extends ContactAvatar {
  ChatAvatar(
    ChatRef chat, {
    super.key,
    required bool isGroup,
    super.title = '',
    super.radius,
    super.hero,
    super.showPresence,
    super.presence,
  }) : super(
         chatKey: chat.key,
         jid: chat.conversationId,
         roomFallback: isGroup ? RoomAvatarMosaic(chat) : null,
       );
}
