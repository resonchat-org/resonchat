// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_controls.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_page.dart';
import 'package:resonchat/ui_features/accounts/remove_account_dialog.dart';
import 'package:resonchat/ui_features/accounts/xmpp/account_profile_page.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';

Future<void> openAccountProfile(
  AppNavigator navigator,
  StoredAccount account,
) async {
  await navigator.openTaskForResult<void>(
    DesktopTask.accountProfile,
    (_) => account.protocol == ProtocolId.matrix
        ? MatrixAccountProfilePage(accountId: account.id)
        : AccountProfilePage(accountId: account.id),
  );
}

class AccountTile extends StatelessWidget {
  AccountTile({required this.account, required this.hub, this.onEnabled})
    : super(key: ValueKey(account.id));

  final VoidCallback? onEnabled;

  final StoredAccount account;
  final AccountHub hub;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final session = hub.session(account.id);
    final state = session?.status ?? ConnectionStatus.disconnected;
    final label =
        session is MatrixSession &&
            account.enabled &&
            state == ConnectionStatus.disconnected
        ? (session.client.isLogged()
              ? l10n.matrixSyncRetry
              : l10n.matrixReconnect)
        : _statusLabel(l10n, state, account.enabled);
    return ListTile(
      onTap: () => openAccountProfile(AppNavigator.of(context), account),
      onLongPress: () => confirmRemoveAccount(
        context,
        accountId: account.id,
        jid: account.userId,
      ),
      leading: ContactAvatar(
        accountId: account.id,
        jid: account.userId,
        title: account.label,
        radius: 22,
      ),
      title: Text(
        account.label,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          '${account.userId}\n$label',
          style: theme.textTheme.bodySmall?.copyWith(
            height: 1.35,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
      isThreeLine: true,
      trailing: AccountSwitch(
        account: account,
        hub: hub,
        onChanged: (enabled) {
          if (enabled) onEnabled?.call();
        },
      ),
    );
  }

  String _statusLabel(
    AppLocalizations l10n,
    ConnectionStatus state,
    bool enabled,
  ) {
    if (!enabled) return l10n.accountDisabled;
    return switch (state) {
      ConnectionStatus.connected => l10n.statusConnected,
      ConnectionStatus.connecting => l10n.connecting,
      ConnectionStatus.disconnected => l10n.statusDisconnected,
    };
  }
}
