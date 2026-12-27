// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Account chooser for multi-account actions (add contact, join/create room).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';

/// Enabled accounts that currently have an open session.
List<StoredAccount> accountsReadyForActions({ProtocolId? protocol}) {
  final hub = accountHub;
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
/// Hidden when there is at most one ready account — no choice to make.
class AccountActionPicker extends ConsumerWidget {
  const AccountActionPicker({
    super.key,
    required this.selectedId,
    required this.onChanged,
    this.accounts,
    this.enabled = true,
  });

  /// Ready accounts; defaults to [accountsReadyForActions].
  final List<StoredAccount>? accounts;

  final String? selectedId;
  final ValueChanged<String> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = accounts ?? accountsReadyForActions();
    if (list.length <= 1) return const SizedBox.shrink();
    final l10n = context.l10n;

    final colors = ref.watch(accountPickerColorsProvider);
    final byId = {for (final a in list) a.id: a};
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: OptionField<String>(
        title: l10n.account,
        value: byId.containsKey(selectedId) ? selectedId : list.first.id,
        options: byId.keys,
        decoration: InputDecoration(helperText: l10n.accountPickerHint),
        leading: (id) => Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: colors[id], shape: BoxShape.circle),
        ),
        label: (id) => '${byId[id]!.label} · ${byId[id]!.userId}',
        onChanged: enabled ? onChanged : null,
      ),
    );
  }
}
