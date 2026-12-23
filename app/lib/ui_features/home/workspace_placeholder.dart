// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';

class WorkspacePlaceholder extends StatelessWidget {
  const WorkspacePlaceholder.chat({super.key}) : _chat = true;
  const WorkspacePlaceholder.contacts({super.key}) : _chat = false;

  final bool _chat;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: Center(
        child: Icon(
          _chat ? Icons.forum_outlined : Icons.people_outline,
          size: 60,
          color: scheme.outlineVariant,
          semanticLabel: _chat
              ? context.l10n.selectConversation
              : context.l10n.contacts,
        ),
      ),
    );
  }
}
