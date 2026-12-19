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
import 'package:resonchat/ui/theme.dart';

class MePage extends ConsumerWidget {
  const MePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final hub = ref.watch(accountHubProvider);
    final accounts = hub.accounts;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.tabMe)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () =>
            Navigator.of(context).pushNamed('/login', arguments: true),
        backgroundColor: tg.accent,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add),
        label: Text(l10n.addAccount),
      ),
      body: accounts.isEmpty
          ? Center(child: Text(l10n.noAccountsYet))
          : ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text(
                    l10n.accounts,
                    style: context.appText.sectionHeader,
                  ),
                ),
                for (var i = 0; i < accounts.length; i++) ...[
                  if (i > 0) Divider(height: 0.5, color: tg.separator),
                  AccountTile(account: accounts[i], hub: hub),
                ],
                const SizedBox(height: 24),
                ListTile(
                  leading: Icon(Icons.settings, color: tg.accent),
                  title: Text(l10n.settings),
                  trailing: Icon(Icons.chevron_right, color: tg.textSecondary),
                  onTap: () => Navigator.of(context).pushNamed('/settings'),
                ),
                const SizedBox(height: 96),
              ],
            ),
    );
  }
}
