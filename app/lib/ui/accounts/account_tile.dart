// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui/accounts/matrix/account_profile_page.dart';
import 'package:resonchat/ui/accounts/remove_account_dialog.dart';
import 'package:resonchat/ui/accounts/xmpp/account_profile_page.dart';
import 'package:resonchat/ui/avatar/contact_avatar.dart';
import 'package:resonchat/ui/home/open_chat.dart';

class AccountTile extends StatefulWidget {
  AccountTile({required this.account, required this.hub, this.onEnabled})
    : super(key: ValueKey(account.id));

  final VoidCallback? onEnabled;

  final StoredAccount account;
  final AccountHub hub;

  @override
  State<AccountTile> createState() => _AccountTileState();
}

class _AccountTileState extends State<AccountTile> {
  bool _saving = false;

  Future<void> _toggle(bool enabled) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.hub.setEnabled(widget.account.id, enabled);
      if (mounted && enabled) widget.onEnabled?.call();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.accountSwitchFailed)),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final hub = widget.hub;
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
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      onTap: account.protocol == ProtocolId.matrix && session == null
          ? null
          : () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => session is MatrixSession
                    ? MatrixAccountProfilePage(
                        session,
                        openChat: (key) {
                          if (context.mounted) openChat(context, key);
                        },
                      )
                    : AccountProfilePage(accountId: account.id),
              ),
            ),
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
        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          '${account.userId}\n$label',
          style: const TextStyle(fontSize: 12.5, height: 1.35),
        ),
      ),
      isThreeLine: true,
      trailing: Switch(
        value: account.enabled,
        onChanged: _saving ? null : _toggle,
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
