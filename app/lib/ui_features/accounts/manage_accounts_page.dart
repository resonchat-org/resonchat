// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations ManageAccountActivity: list accounts, enable/disable, add.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/mobile_tab_route.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_features/accounts/account_tile.dart';

class ManageAccountsPage extends ConsumerWidget {
  const ManageAccountsPage({super.key}) : _isMe = false;
  const ManageAccountsPage.me({super.key}) : _isMe = true;

  final bool _isMe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hub = ref.watch(accountHubProvider);
    final accounts = hub.accounts;
    void enterChatsIfReady() {
      if (ModalRoute.of(context)?.isFirst == true && hub.hasEnabledAccounts) {
        Navigator.of(context).pushReplacementNamed('/chats');
      }
    }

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
                ExpressiveTile(
                  icon: Icons.settings_outlined,
                  title: l10n.settings,
                  onTap: () => AppNavigator.of(context).openSettings(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    return ExpressiveScaffold(
      title: _isMe ? l10n.tabMe : l10n.accounts,
      automaticallyImplyLeading: !_isMe,
      body: _isMe ? MobileTabBody(child: body) : body,
      actions: [
        IconButton(
          tooltip: l10n.addAccount,
          icon: const Icon(Icons.person_add_alt_1),
          onPressed: () => AppNavigator.of(context).addAccount(),
        ),
      ],
    );
  }
}
