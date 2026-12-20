// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations ManageAccountActivity: list accounts, enable/disable, add.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/accounts/account_tile.dart';
import 'package:resonchat/ui/expressive.dart';

class ManageAccountsPage extends ConsumerWidget {
  const ManageAccountsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hub = ref.watch(accountHubProvider);
    final accounts = hub.accounts;
    return ExpressiveScaffold(
      title: l10n.accounts,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).pushNamed(
          '/login',
          arguments: true, // add-account mode
        ),
        icon: const Icon(Icons.person_add_alt_1),
        label: Text(l10n.addAccount),
      ),
      body: accounts.isEmpty
          ? ExpressiveEmptyState(
              icon: Icons.people_outline,
              title: l10n.noAccountsYet,
            )
          : ListView(
              padding: const EdgeInsets.only(top: 8, bottom: 112),
              children: [
                ExpressiveSectionLabel(l10n.accounts),
                ExpressiveEntrance(
                  child: ExpressiveGroup(
                    dividers: true,
                    children: [
                      for (final account in accounts)
                        AccountTile(
                          account: account,
                          hub: hub,
                          onEnabled: () {
                            // Only the startup route needs to enter the chat shell.
                            if (ModalRoute.of(context)?.isFirst == true &&
                                hub.hasEnabledAccounts) {
                              Navigator.of(context)
                                  .pushReplacementNamed('/chats');
                            }
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
