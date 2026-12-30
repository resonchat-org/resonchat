// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/widgets/search_filter.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';

Widget? searchAccountFilter(
  WidgetRef ref,
  String? accountId,
  ValueChanged<String?> onChanged,
) {
  final context = ref.context;
  final accounts = ref.watch(accountHubProvider).accounts;
  final enabled = accounts.where((a) => a.enabled);
  if (accountId == null && enabled.length < 2) return null;
  final byId = {for (final a in enabled) a.id: a};
  final selected = byId[accountId];
  Widget trigger(VoidCallback? open) => SearchFilterButton(
    selected?.label ?? context.l10n.account,
    leading: accountId == null ? null : AccountDot(accountId),
    onPressed: open,
    onClear: accountId == null ? null : () => onChanged(null),
  );
  if (byId.length < 2) return trigger(null);
  return OptionButton<String>(
    title: context.l10n.account,
    current: selected?.id,
    options: byId.keys,
    label: (id) => accountLabel(byId[id]!),
    labelBuilder: (id) => AccountInlineLabel.forAccount(byId[id]!),
    onSelected: onChanged,
    triggerBuilder: trigger,
  );
}
