// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';

/// Account block list or room ban with an optional reason.
class BanListTile extends StatelessWidget {
  const BanListTile({
    super.key,
    required this.address,
    required this.removeTooltip,
    required this.onRemove,
    this.detail,
    this.enabled = true,
  });

  final String address;
  final String? detail;
  final String removeTooltip;
  final VoidCallback? onRemove;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final d = detail?.trim();
    return ListTile(
      leading: Icon(Icons.block, color: tg.danger),
      title: Text(address),
      subtitle: d != null && d.isNotEmpty ? Text(d) : null,
      trailing: IconButton(
        tooltip: removeTooltip,
        onPressed: enabled ? onRemove : null,
        icon: const Icon(Icons.lock_open),
      ),
    );
  }
}
