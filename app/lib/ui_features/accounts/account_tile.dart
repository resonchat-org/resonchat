// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_controls.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_page.dart';
import 'package:resonchat/ui_features/accounts/remove_account_dialog.dart';
import 'package:resonchat/ui_features/accounts/xmpp/account_profile_page.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/profile/profile_scaffold.dart';

Future<void> openAccountProfile(
  AppNavigator navigator,
  AccountHub hub,
  StoredAccount account,
) async {
  final session = hub.session(account.id);
  if (account.protocol == ProtocolId.matrix && session is! MatrixSession) {
    await navigator.openTaskForResult<void>(
      DesktopTask.accountProfile,
      (context) => ProfileScaffold(
        title: account.label,
        sections: [
          PageSection.list(context.l10n.actions, Icons.more_horiz, [
            ListTile(
              title: Text(account.label),
              leading: ContactAvatar(
                accountId: account.id,
                jid: account.userId,
                title: account.label,
              ),
            ),
            DesktopAccountControls(account),
          ]),
        ],
      ),
    );
    return;
  }
  await navigator.openTaskForResult<void>(
    DesktopTask.accountProfile,
    (_) => session is MatrixSession
        ? MatrixAccountProfilePage(
            session,
            openChat: (key) {
              if (navigator.navigator.mounted) {
                openChat(navigator.navigator.context, key);
              }
            },
          )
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
      onTap: account.protocol == ProtocolId.matrix && session == null
          ? null
          : () => openAccountProfile(AppNavigator.of(context), hub, account),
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
