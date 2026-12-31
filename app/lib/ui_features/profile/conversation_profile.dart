// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chat/chat_viewmodel.dart';
import 'package:resonchat/ui_features/chat/xmpp/chat_actions.dart';
import 'package:resonchat/ui_features/contacts/xmpp/contact_profile_page.dart';
import 'package:resonchat/ui_features/room/matrix/room_profile_page.dart';
import 'package:resonchat/ui_features/room/xmpp/room_profile_page.dart';

Future<void> openConversationProfile(
  BuildContext context, {
  required String chatJid,
  required bool group,
  required bool embedded,
  FocusNode? focus,
}) async {
  final chat = ChatRef.tryParse(chatJid)!;
  final peer = chat.conversationId;
  final owner = accountHub.session(chat.accountId);
  final navigator = AppNavigator.of(context);
  final task = group ? DesktopTask.roomProfile : DesktopTask.contactProfile;
  final container = ProviderScope.containerOf(context, listen: false);

  void leave() {
    if (!embedded) {
      Navigator.of(context).maybePop();
    } else if (container.read(selectedChatArgsProvider)?.chatKey == chatJid) {
      clearSelectedChat(context);
    }
  }

  if (owner is MatrixSession) {
    final left = await navigator.openTaskForResult<bool>(
      task,
      (_) => MatrixRoomProfilePage(owner, roomId: peer),
    );
    if (left == true && context.mounted) leave();
    return;
  }
  if (owner is! XmppSession) return;
  if (!group) {
    await navigator.openTaskForResult<void>(
      task,
      (_) => XmppContactProfilePage(chatJid: chatJid),
      settings: RouteSettings(name: '/profile', arguments: chatJid),
    );
    return;
  }
  final result = await navigator.openTaskForResult<RoomProfileResult>(
    task,
    (_) => RoomProfilePage(chatJid: chatJid),
    settings: RouteSettings(name: '/room-profile', arguments: chatJid),
  );
  if (!context.mounted || result == null) return;
  final effect = await XmppRoomActions(owner).applyMemberResult(
    roomJid: peer,
    leaving: result.leaving,
    destroyed: result.destroyed,
    jid: result.jid,
    mucPmNick: result.privateRecipient?.nick,
  );
  if (!context.mounted) return;
  switch (effect.kind) {
    case ChatMemberEffectKind.left:
      if (result.destroyed) {
        AppNotice.of(context).success(context.l10n.destroyRoomSucceeded);
      }
      leave();
    case ChatMemberEffectKind.syncFailed:
      AppNotice.of(context).error(context.l10n.bookmarkSyncFailed);
    case ChatMemberEffectKind.destroyFailed:
      AppNotice.of(context).error(
        describeRoomError(
          context.l10n,
          effect.error,
          context.l10n.destroyRoomFailed,
        ),
      );
    case ChatMemberEffectKind.openChat:
      openChat(
        context,
        ChatRef(accountId: chat.accountId, conversationId: effect.jid!).key,
      );
    case ChatMemberEffectKind.privateMessage:
      final bool hasDraft;
      try {
        hasDraft = await owner.db.draftsDao.xmppDraft(peer) != null;
      } on FormatException {
        if (context.mounted) {
          AppNotice.of(context).error(context.l10n.privateRecipientUnavailable);
        }
        return;
      }
      if (!context.mounted ||
          !identical(accountHub.session(chat.accountId), owner)) {
        return;
      }
      final current = container.read(chatViewModelProvider(chatJid));
      if (hasDraft ||
          current.sending ||
          current.pickingFile ||
          current.privateRecipient != null &&
              current.privateRecipient != result.privateRecipient) {
        AppNotice.of(context).error(context.l10n.composerAlreadyInUse);
        return;
      }
      if (focus == null) openChat(context, chatJid);
      container
          .read(chatViewModelProvider(chatJid).notifier)
          .setPrivateRecipient(result.privateRecipient);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) focus?.requestFocus();
      });
    case ChatMemberEffectKind.none:
      break;
  }
}
