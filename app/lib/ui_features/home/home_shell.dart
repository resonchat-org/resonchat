// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/navigation/external_input.dart';
import 'package:resonchat/ui_features/blog/xmpp/blogs_page.dart';
import 'package:resonchat/ui_features/chat/chat_page.dart';
import 'package:resonchat/ui_features/chats/chats_page.dart';
import 'package:resonchat/ui_features/contacts/contacts_page.dart';
import 'package:resonchat/ui_features/home/desktop_shell.dart';
import 'package:resonchat/ui_features/home/mobile_shell.dart';
import 'package:resonchat/ui_features/home/shell_actions.dart';
import 'package:resonchat/ui_features/home/workspace_placeholder.dart';
import 'package:resonchat/ui_features/spaces/matrix/spaces_page.dart';

/// Route `/chats`.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with ChatSessionBinding {
  late final ExternalInput externalInput;
  final _listWidth = ValueNotifier<double?>(null);

  @override
  void initState() {
    super.initState();
    externalInput = ExternalInput(context);
  }

  @override
  void dispose() {
    externalInput.dispose();
    _listWidth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    remindPendingRequests(context, ref);
    if (!AppLayout.isDesktop) {
      return const MobileColumns(list: ChatsPage());
    }

    final chat = watchActiveChat(ref.watch(selectedChatArgsProvider));
    final index = ref.watch(desktopTabProvider);
    Widget workspace(int position, Widget content) => TickerMode(
      enabled: index == position,
      child: ExcludeFocus(excluding: index != position, child: content),
    );
    return WorkspaceListWidth(
      notifier: _listWidth,
      child: IndexedStack(
        index: index,
        sizing: StackFit.expand,
        children: [
          workspace(
            0,
            TwoColumnLayout(
              resizable: true,
              list: ChatsPage(activeChatKey: chat?.chatKey),
              detail: chat == null
                  ? const WorkspacePlaceholder.chat()
                  : ChatPage(chat),
            ),
          ),
          workspace(1, const ContactsPage()),
          if (ref.watch(hasXmppProvider))
            workspace(2, const BlogsPage())
          else
            const SizedBox.shrink(),
          if (index == 3) const SpacesTab(),
        ],
      ),
    );
  }
}
