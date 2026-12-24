// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';

/// The block/unblock entry in the conversation's menu.
///
/// The wording is the point. "Block" in other apps implies the messages stop
/// arriving, and users believe it: they block someone and then trust that
/// there is nothing left to read. The server still routes them — what blocking
/// does is stop *us* from opening them — so this says exactly that, in the
/// place where the decision is made.
class BlockContactTile extends StatelessWidget {
  const BlockContactTile({
    super.key,
    required this.contact,
    required this.blocked,
    required this.onToggle,
  });

  final String contact;
  final bool blocked;
  final Future<void> Function() onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return ListTile(
      leading: Icon(
        blocked ? Icons.lock_open : Icons.block,
        color: blocked ? theme.colorScheme.primary : theme.colorScheme.error,
      ),
      title: Text(
        blocked ? l10n.unblockContact(contact) : l10n.blockContact(contact),
      ),
      subtitle: Text(
        blocked ? l10n.unblockContactSubtitle : l10n.blockContactSubtitle,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      onTap: onToggle,
    );
  }
}
