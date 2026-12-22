// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations ManageAccountActivity: list accounts, enable/disable, add.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_tile.dart';
import 'package:resonchat/ui_features/expressive.dart';

class ManageAccountsPage extends ConsumerWidget {
  const ManageAccountsPage({super.key}) : _isMe = false;
  const ManageAccountsPage.me({super.key}) : _isMe = true;

  final bool _isMe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final hub = ref.watch(accountHubProvider);
    final accounts = hub.accounts;
    final inWindow = DesktopWindows.containsTask(context);
    void enterChatsIfReady() {
      if (!inWindow &&
          ModalRoute.of(context)?.isFirst == true &&
          hub.hasEnabledAccounts) {
        Navigator.of(context).pushReplacementNamed('/chats');
      }
    }

    final addAccount = FloatingActionButton.extended(
      onPressed: () => Navigator.of(context).pushNamed(
        '/login',
        arguments: true, // add-account mode
      ),
      icon: const Icon(Icons.person_add_alt_1),
      label: Text(l10n.addAccount),
    );
    final body = ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        if (accounts.isEmpty)
          ExpressiveEmptyState(
            icon: Icons.people_outline,
            title: l10n.noAccountsYet,
          )
        else ...[
          ExpressiveSectionLabel(l10n.accounts),
          ExpressiveEntrance(
            child: ExpressiveGroup(
              dividers: true,
              children: [
                for (final account in accounts)
                  AccountTile(
                    account: account,
                    hub: hub,
                    onEnabled: _isMe ? null : enterChatsIfReady,
                  ),
              ],
            ),
          ),
        ],
        if (_isMe) ...[
          ExpressiveSectionLabel(l10n.settings),
          ExpressiveEntrance(
            index: 1,
            child: ExpressiveGroup(
              children: [
                ListTile(
                  leading: Icon(Icons.settings, color: tg.accent),
                  title: Text(l10n.settings),
                  trailing: Icon(Icons.chevron_right, color: tg.textSecondary),
                  onTap: () => AppNavigator.of(context).openSettings(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    if (inWindow) {
      return Scaffold(body: body, floatingActionButton: addAccount);
    }
    return ExpressiveScaffold(
      title: _isMe ? l10n.tabMe : l10n.accounts,
      actions: _isMe
          ? [
              IconButton(
                tooltip: l10n.settings,
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => AppNavigator.of(context).openSettings(),
              ),
            ]
          : null,
      body: body,
      floatingActionButton: addAccount,
    );
  }
}
