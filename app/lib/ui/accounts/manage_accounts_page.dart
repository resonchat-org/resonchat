// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations ManageAccountActivity: list accounts, enable/disable, add.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/accounts/account_tile.dart';
import 'package:resonchat/ui/theme.dart';

class ManageAccountsPage extends ConsumerWidget {
  const ManageAccountsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final hub = ref.watch(accountHubProvider);
    final accounts = hub.accounts;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.accounts)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).pushNamed(
          '/login',
          arguments: true, // add-account mode
        ),
        backgroundColor: tg.accent,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add),
        label: Text(l10n.addAccount),
      ),
      body: accounts.isEmpty
          ? Center(child: Text(l10n.noAccountsYet))
          : ListView.separated(
              itemCount: accounts.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 0.5, color: tg.separator),
              itemBuilder: (context, i) => AccountTile(
                account: accounts[i],
                hub: hub,
                onEnabled: () {
                  // Only the startup route needs to enter the chat shell.
                  if (ModalRoute.of(context)?.isFirst == true &&
                      hub.hasEnabledAccounts) {
                    Navigator.of(context).pushReplacementNamed('/chats');
                  }
                },
              ),
            ),
    );
  }
}
