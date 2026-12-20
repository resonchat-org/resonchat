// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Me tab: accounts management. Settings is a list row here; AppBar has none
// (Chats / Contacts keep settings in the top-right).

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/accounts/account_tile.dart';
import 'package:resonchat/ui/expressive.dart';

class MePage extends ConsumerWidget {
  const MePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hub = ref.watch(accountHubProvider);
    final accounts = hub.accounts;
    return ExpressiveScaffold(
      title: l10n.tabMe,
      actions: [
        IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: l10n.settings,
          onPressed: () => Navigator.of(context).pushNamed('/settings'),
        ),
      ],
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () =>
            Navigator.of(context).pushNamed('/login', arguments: true),
        icon: const Icon(Icons.person_add_alt_1),
        label: Text(l10n.addAccount),
      ),
      body: accounts.isEmpty
          ? ExpressiveEmptyState(
              icon: Icons.person_add_alt_1_outlined,
              title: l10n.noAccountsYet,
            )
          : ListView(
              padding: const EdgeInsets.only(top: 8, bottom: 112),
              children: [
                ExpressiveSectionLabel(l10n.accounts),
                ExpressiveEntrance(
                  index: 0,
                  child: ExpressiveGroup(
                    dividers: true,
                    children: [
                      for (final account in accounts)
                        AccountTile(account: account, hub: hub),
                    ],
                  ),
                ),
                ExpressiveSectionLabel(l10n.settings),
                ExpressiveEntrance(
                  index: 1,
                  child: ExpressiveGroup(
                    children: [
                      ExpressiveTile(
                        icon: Icons.settings_outlined,
                        title: l10n.settings,
                        onTap: () =>
                            Navigator.of(context).pushNamed('/settings'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
