// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Side pane when no conversation is selected (FluffyChat `EmptyPage`).

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/expressive.dart';

class EmptyChatPane extends StatelessWidget {
  const EmptyChatPane({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ExpressiveBackdrop(
      child: Center(
        child: ExpressiveEntrance(
          child: ExpressiveEmptyState(
            icon: Icons.forum_outlined,
            title: l10n.selectConversation,
          ),
        ),
      ),
    );
  }
}
