// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_features/chats/chat_row.dart';

class ArchivePage extends ConsumerWidget {
  const ArchivePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final archived = ref.watch(archivedChatsProvider);

    return ExpressiveScaffold(
      title: l10n.archived,
      body: archived.when(
        data: (list) {
          if (list.isEmpty) {
            return ExpressiveEmptyState(
              icon: Icons.inventory_2_outlined,
              title: l10n.noArchivedConversations,
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: list.length,
            itemBuilder: (context, i) {
              final entry = list[i];
              return ChatRow(
                key: ValueKey(entry.ref.key),
                entry: entry,
                onOpen: () => openChat(context, entry.ref.key),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: TextButton.icon(
            icon: const Icon(Icons.refresh),
            label: Text(l10n.retry),
            onPressed: () => ref.invalidate(archivedChatsProvider),
          ),
        ),
      ),
    );
  }
}
