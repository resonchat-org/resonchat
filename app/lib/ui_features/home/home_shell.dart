// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/layout/desktop_shell.dart';
import 'package:resonchat/ui_core/layout/mobile_shell.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/external_input.dart';
import 'package:resonchat/ui_features/blog/blogs_page.dart';
import 'package:resonchat/ui_features/chat/chat_page.dart';
import 'package:resonchat/ui_features/chats/chats_page.dart';
import 'package:resonchat/ui_features/contacts/contacts_page.dart';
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
  @override
  void initState() {
    super.initState();
    externalInput = ExternalInput(context);
  }

  @override
  void dispose() {
    externalInput.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    remindPendingRequests(context, ref);
    if (AppLayout.of(context) != AppLayout.desktop) {
      return const MobileColumns(list: ChatsPage());
    }

    final chat = watchActiveChat(ref.watch(selectedChatArgsProvider));
    final index = ref.watch(desktopTabProvider);
    final sessions = ref.watch(spaceSessionsProvider);
    Widget workspace(int position, Widget content) => TickerMode(
      enabled: index == position,
      child: ExcludeFocus(excluding: index != position, child: content),
    );
    return IndexedStack(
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
                : ChatPage(chat, embedded: true),
          ),
        ),
        workspace(1, const ContactsPage()),
        if (ref.watch(hasXmppProvider))
          workspace(2, const BlogsPage())
        else
          const SizedBox.shrink(),
        if (sessions.isNotEmpty && index == 3)
          if (sessions.length == 1)
            MatrixSpacesPage(
              sessions.single,
              null,
              key: ObjectKey(sessions.single),
            )
          else
            Scaffold(
              appBar: AppBar(title: Text(context.l10n.matrixSpaces)),
              body: ListView(
                children: [
                  for (final session in sessions)
                    ListTile(
                      leading: const Icon(Icons.hub_outlined),
                      title: Text(session.account.label),
                      subtitle: Text(session.account.userId),
                      onTap: () => showMatrixSpaces(context, session),
                    ),
                ],
              ),
            ),
      ],
    );
  }
}
