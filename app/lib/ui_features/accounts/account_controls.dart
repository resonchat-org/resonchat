// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/remove_account_dialog.dart';

class AccountSwitch extends StatefulWidget {
  const AccountSwitch({
    super.key,
    required this.account,
    required this.hub,
    required this.onChanged,
  });

  final Account account;
  final AccountHub hub;
  final ValueChanged<bool> onChanged;

  @override
  State<AccountSwitch> createState() => _AccountSwitchState();
}

class _AccountSwitchState extends State<AccountSwitch> {
  bool _saving = false;

  Future<void> _toggle(bool enabled) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.hub.setEnabled(widget.account.id, enabled);
      if (mounted) widget.onChanged(enabled);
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
  Widget build(BuildContext context) => Switch(
    value: widget.account.enabled,
    onChanged: _saving ? null : _toggle,
  );
}

class DesktopAccountControls extends ConsumerWidget {
  const DesktopAccountControls(this.account, {super.key});
  final Account account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hub = ref.read(accountHubProvider);
    final l = context.l10n;
    final window = Navigator.of(context);
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.manage_accounts_outlined),
          title: Text(l.enableAccount),
          subtitle: Text(account.userId),
          trailing: AccountSwitch(
            account: account,
            hub: hub,
            onChanged: (_) => DesktopWindows.close(window.context),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.person_remove_outlined),
          title: Text(l.removeAccount),
          onTap: () async {
            await confirmRemoveAccount(
              context,
              accountId: account.id,
              jid: account.userId,
            );
            if (window.mounted &&
                !hub.accounts.any((a) => a.id == account.id)) {
              DesktopWindows.close(window.context);
            }
          },
        ),
      ],
    );
  }
}
