// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/visual_hash.dart';

/// Use the full stored order, including disabled accounts. Protocol filters
/// and session availability must not change an account's position.
final accountPickerColorsProvider = Provider<Map<String, Color>>((ref) {
  final accounts = ref.watch(accountHubProvider).accounts;
  return {
    for (final (index, account) in accounts.indexed)
      account.id: _accentAt(index),
  };
});

// A golden-angle step keeps adjacent accounts apart and lets us append
// accounts without redistributing existing hues or cycling a fixed palette.
Color _accentAt(int index) {
  final hue = (214 + index * 137.507764) % 360;
  return HSLColor.fromAHSL(1, hue, 0.55, 0.48).toColor();
}

/// Deterministic vivid color from [accountBareJid].
Color accountAccent(String accountBareJid) {
  final key = accountBareJid.trim().toLowerCase();
  if (key.isEmpty) return const Color(0xFF3D9BD4);
  final hue = (visualHash(key) % 360).toDouble();
  return HSLColor.fromAHSL(1, hue, 0.55, 0.48).toColor();
}

/// Short label for list rows (`alice@ex.com` → `alice@ex.com`, long → truncate).
String accountViaLabel(String accountBareJid, {int maxLen = 28}) {
  final jid = accountBareJid.trim();
  if (jid.length <= maxLen) return jid;
  final at = jid.indexOf('@');
  if (at <= 0) return '${jid.substring(0, maxLen - 1)}…';
  final local = jid.substring(0, at);
  final domain = jid.substring(at + 1);
  if (local.length + 1 + domain.length <= maxLen) return jid;
  final keepLocal = (maxLen - domain.length - 2).clamp(1, local.length);
  return '${local.substring(0, keepLocal)}…@$domain';
}
