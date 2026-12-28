// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/state/providers.dart';

String accountLabel(Account account) => account.label == account.userId
    ? account.userId
    : '${account.label} · ${account.userId}';

typedef AccountMarker = ({Color color, String label, String userId});

/// Use the full stored order, including disabled accounts. Protocol filters
/// and session availability must not change an account's position.
final accountMarkersProvider = Provider<Map<String, AccountMarker>>((ref) {
  final accounts = ref.watch(accountHubProvider).accounts;
  return {
    for (final (index, account) in accounts.indexed)
      account.id: (
        color: _accentAt(index),
        label: account.label,
        userId: account.userId,
      ),
  };
});

// A golden-angle step keeps adjacent accounts apart and lets us append
// accounts without redistributing existing hues or cycling a fixed palette.
Color _accentAt(int index) {
  final hue = (214 + index * 137.507764) % 360;
  return HSLColor.fromAHSL(1, hue, 0.55, 0.48).toColor();
}

class AccountDot extends ConsumerWidget {
  const AccountDot(this.accountId, {super.key});
  final String accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = ref.watch(
      accountMarkersProvider.select((markers) => markers[accountId]?.color),
    );
    if (color == null) return const SizedBox.shrink();
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
