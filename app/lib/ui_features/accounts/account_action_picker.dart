// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Account chooser for multi-account actions (add contact, join/create room).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';

/// Enabled accounts that currently have an open session.
List<StoredAccount> accountsReadyForActions({ProtocolId? protocol}) =>
    _readyAccounts(accountHub, protocol);

List<StoredAccount> _readyAccounts(AccountHub hub, ProtocolId? protocol) {
  return [
    for (final a in hub.accounts)
      if ((protocol == null || a.protocol == protocol) &&
          a.enabled &&
          hub.session(a.id) != null)
        a,
  ];
}

/// Default account for an action sheet.
///
/// Prefers [preferred] when it is still ready, else the hub primary, else the
/// first ready account.
String? defaultActionAccountId({String? preferred, ProtocolId? protocol}) {
  final accounts = accountsReadyForActions(protocol: protocol);
  if (accounts.isEmpty) return null;
  if (preferred != null && accounts.any((a) => a.id == preferred)) {
    return preferred;
  }
  final primary = accountHub.primarySession?.account.id;
  if (primary != null && accounts.any((a) => a.id == primary)) {
    return primary;
  }
  return accounts.first.id;
}

/// Dropdown to pick which account performs an outbound action.
///
/// Keep the field visible if the previous selection is no longer available.
class AccountActionPicker extends ConsumerWidget {
  const AccountActionPicker({
    super.key,
    required this.selectedId,
    required this.onChanged,
    this.protocol,
    this.enabled = true,
  });

  final ProtocolId? protocol;

  final String? selectedId;
  final ValueChanged<String> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(accountHubProvider.select((hub) => hub.sessionRevision));
    final list = _readyAccounts(ref.read(accountHubProvider), protocol);
    final byId = {for (final a in list) a.id: a};
    final current = byId[selectedId];
    if (list.isEmpty || (list.length == 1 && current != null)) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: OptionField<String>(
        title: l10n.account,
        value: current?.id,
        hint: l10n.accountPickerHint,
        options: byId.keys,
        decoration: InputDecoration(
          helperText: current == null ? null : l10n.accountPickerHint,
        ),
        labelBuilder: (id) => AccountInlineLabel.forAccount(byId[id]!),
        label: (id) => accountLabel(byId[id]!),
        onChanged: enabled ? onChanged : null,
      ),
    );
  }
}
