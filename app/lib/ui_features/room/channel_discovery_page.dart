// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/room/matrix/directory_page.dart';
import 'package:resonchat/ui_features/room/xmpp/channel_discovery_page.dart';

Future<void> showChannelDiscoveryPage(
  BuildContext context, {
  String? accountId,
}) async {
  final key = await AppNavigator.of(context).openTaskForResult<String>(
    DesktopTask.channelDiscovery,
    (_) => ChannelDiscoveryPage(initialAccountId: accountId),
  );
  if (key != null && context.mounted) openChat(context, key);
}

class ChannelDiscoveryPage extends ConsumerStatefulWidget {
  const ChannelDiscoveryPage({super.key, this.initialAccountId});

  final String? initialAccountId;

  @override
  ConsumerState<ChannelDiscoveryPage> createState() =>
      _ChannelDiscoveryPageState();
}

class _ChannelDiscoveryPageState extends ConsumerState<ChannelDiscoveryPage> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final sessions = ref.watch(activeSessionsProvider);
    final id = defaultActionAccountId(
      preferred: _selected ?? widget.initialAccountId,
    );
    final session = sessions.where((s) => s.account.id == id).firstOrNull;
    final l = context.l10n;
    return Scaffold(
      appBar: DesktopWindows.isTaskRoot(context)
          ? null
          : AppBar(title: Text(l.discoverChannels)),
      body: SafeArea(
        child: Column(
          children: [
            if (sessions.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: AccountActionPicker(
                  selectedId: id,
                  onChanged: (value) => setState(() => _selected = value),
                ),
              ),
            Expanded(
              child: switch (session) {
                MatrixSession() => MatrixDirectory(
                  session,
                  key: ObjectKey(session),
                ),
                XmppSession() => XmppDirectory(
                  session,
                  key: ObjectKey(session),
                ),
                _ => Center(child: Text(l.noAccountReady)),
              },
            ),
          ],
        ),
      ),
    );
  }
}
