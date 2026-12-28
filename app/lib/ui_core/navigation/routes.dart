// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/layout/mobile_shell.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/mobile_tab_route.dart';
import 'package:resonchat/ui_core/navigation/mobile_tabs.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_features/accounts/manage_accounts_page.dart';
import 'package:resonchat/ui_features/blog/blogs_page.dart';
import 'package:resonchat/ui_features/chat/chat_page.dart';
import 'package:resonchat/ui_features/chats/chats_page.dart';
import 'package:resonchat/ui_features/contacts/contacts_page.dart';
import 'package:resonchat/ui_features/contacts/xmpp/contact_profile_page.dart';
import 'package:resonchat/ui_features/home/home_shell.dart';
import 'package:resonchat/ui_features/login/login_page.dart';
import 'package:resonchat/ui_features/login/welcome_page.dart';
import 'package:resonchat/ui_features/room/xmpp/room_profile_page.dart';
import 'package:resonchat/ui_features/security/xmpp/security_page.dart';
import 'package:resonchat/ui_features/settings/settings_page.dart';
import 'package:resonchat/ui_features/spaces/matrix/spaces_page.dart';

Route<dynamic>? buildAppRoute(RouteSettings settings) {
  switch (settings.name) {
    case '/welcome':
      return AppPageRoute<void>(
        settings: settings,
        builder: (_) => const WelcomePage(),
      );
    case '/login':
      final addAccount = settings.arguments == true;
      return AppPageRoute<void>(
        settings: settings,
        builder: (_) => LoginPage(addAccountMode: addAccount),
      );
    case '/chats':
      return MobileTabRoute(
        settings: settings,
        builder: (_) => const HomeShell(),
      );
    case '/contacts':
      return MobileTabRoute(
        settings: settings,
        builder: (_) => const ContactsPage(),
      );
    case '/blogs':
      return MobileTabRoute(
        settings: settings,
        builder: (_) => const AccountTab(MobileTab.blogs, child: BlogsPage()),
      );
    case '/spaces':
      if (AppLayout.isDesktop) return null;
      return MobileTabRoute(
        settings: settings,
        builder: (_) => const AccountTab(MobileTab.spaces, child: SpacesTab()),
      );
    case '/me':
      if (AppLayout.isDesktop) return null;
      return MobileTabRoute(
        settings: settings,
        builder: (_) => const ManageAccountsPage.me(),
      );
    case '/chat':
      if (AppLayout.isDesktop) return null;
      final args = OpenChatArgs.parse(settings.arguments);
      if (args == null) return null;
      return MobileTabRoute(
        settings: settings,
        builder: (_) => _MobileConversation(args),
      );
    case '/profile':
      return AppPageRoute<void>(
        settings: settings,
        builder: (_) =>
            XmppContactProfilePage(chatJid: settings.arguments! as String),
      );
    case '/room-profile':
      return AppPageRoute<RoomProfileResult>(
        settings: settings,
        builder: (_) => RoomProfilePage(chatJid: settings.arguments! as String),
      );
    case '/encryption':
      return AppPageRoute<void>(
        settings: settings,
        builder: (_) => SecurityPage(chatJid: settings.arguments! as String),
      );
    case '/settings':
      return AppPageRoute<void>(
        settings: settings,
        builder: (_) => const SettingsPage(),
      );
    case '/accounts':
      return AppPageRoute<void>(
        settings: settings,
        builder: (_) => const ManageAccountsPage(),
      );
  }
  return null;
}

/// A selection from the adjacent list changes only the detail pane. Back
/// leaves this route once, regardless of how many rows were selected.
class _MobileConversation extends ConsumerStatefulWidget {
  const _MobileConversation(this.initial);
  final OpenChatArgs initial;

  @override
  ConsumerState<_MobileConversation> createState() =>
      _MobileConversationState();
}

class _MobileConversationState extends ConsumerState<_MobileConversation>
    with ChatSessionBinding {
  late OpenChatArgs _current = widget.initial;

  @override
  Widget build(BuildContext context) {
    final chat = watchActiveChat(_current);
    if (chat == null) {
      // An account can be disabled while an account page covers this chat.
      // Remove only this route, leaving the current page and dialogs intact.
      final route = ModalRoute.of(context)!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !route.isActive) return;
        final account = _current.accountId;
        if (account != null &&
            ref.read(accountSessionProvider(account)) != null) {
          return;
        }
        route.navigator!.removeRoute(route);
      });
      return const SizedBox.shrink();
    }
    return MobileColumns(
      list: ChatsPage(
        activeChatKey: chat.chatKey,
        onSelect: (args) => setState(() => _current = args),
      ),
      detail: ChatPage(chat),
    );
  }
}
