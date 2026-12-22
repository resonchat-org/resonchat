// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';
import 'package:resonchat/ui_features/chat/xmpp/chat_actions.dart';
import 'package:resonchat/ui_features/room/matrix/room_profile_page.dart';
import 'package:resonchat/ui_features/room/xmpp/room_profile_page.dart';

Future<void> openConversationProfile(
  BuildContext context, {
  required String chatJid,
  required ChatUiState ui,
  required XmppChatActions? xmpp,
  required bool embedded,
  required FocusNode focus,
}) async {
  final peer = ChatRef.tryParse(chatJid)!.conversationId;
  final owner = sessionForChat(chatJid);
  if (owner is MatrixSession) {
    final left = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => MatrixRoomProfilePage(owner, roomId: peer),
      ),
    );
    if (left == true && context.mounted) {
      if (embedded) {
        clearSelectedChat(context);
      } else {
        Navigator.pop(context);
      }
    }
    return;
  }

  if (!ui.isGroup) {
    await Navigator.of(context).pushNamed('/profile', arguments: chatJid);
    return;
  }
  final chat = ui.room;
  if (chat == null) return;
  // About/subject lives on the room profile; AppBar subtitle stays member count.
  final result = await Navigator.of(context)
      .pushNamed<RoomProfileResult>('/room-profile', arguments: chatJid);
  if (!context.mounted || result == null) return;
  final effect = await xmpp!.applyMemberResult(
    roomJid: chat.id,
    leaving: result.leaving,
    destroyed: result.destroyed,
    jid: result.jid,
    mucPmNick: result.mucPmNick,
  );
  if (!context.mounted) return;
  switch (effect.kind) {
    case ChatMemberEffectKind.left:
      if (result.destroyed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.destroyRoomSucceeded)),
        );
      }
      if (embedded) {
        clearSelectedChat(context);
      } else {
        unawaited(Navigator.of(context).maybePop());
      }
    case ChatMemberEffectKind.destroyFailed:
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.destroyRoomFailed)));
    case ChatMemberEffectKind.openChat:
      final accountId = ChatRef.tryParse(chatJid)!.accountId;
      openChat(
        context,
        ChatRef(accountId: accountId, conversationId: effect.jid!).key,
      );
    case ChatMemberEffectKind.privateMessage:
      // Conversations privateMessageWith / nextCounterpart: stay in room UI.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) focus.requestFocus();
      });
    case ChatMemberEffectKind.none:
      break;
  }
}
