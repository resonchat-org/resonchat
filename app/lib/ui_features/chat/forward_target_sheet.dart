// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';

/// Picks a conversation to forward into.
class ForwardTargetSheet extends ConsumerWidget {
  const ForwardTargetSheet({
    super.key,
    required this.selectionCount,
    this.matrixAccountId,
    required this.subtitle,
  });

  /// How many messages the user is forwarding (may be 1 after merge).
  final int selectionCount;
  final String? matrixAccountId;

  /// Resend vs XEP-0297 explanation under the title.
  final String subtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tg = context.appColors;
    final l10n = context.l10n;
    final chats = ref
        .watch(chatsProvider)
        .whenData(
          (list) => list
              .where(
                (entry) => matrixAccountId == null
                    ? entry.account.protocol == ProtocolId.xmpp
                    : entry.account.id == matrixAccountId,
              )
              .toList(),
        );
    final count = selectionCount;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      builder: (context, controller) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(
                count <= 1 ? l10n.forward : l10n.selectedCount(count),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(subtitle, style: context.appText.caption),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: chats.when(
                data: (list) => list.isEmpty
                    ? Center(child: Text(l10n.noConversationsYet))
                    : ListView.builder(
                        controller: controller,
                        itemCount: list.length,
                        itemBuilder: (context, i) {
                          final entry = list[i];
                          final chat = entry.chat;
                          final title = chat.conversationName;
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundColor: tg.accent.withValues(
                                alpha: 0.18,
                              ),
                              child: Text(
                                title.isEmpty ? '?' : title[0].toUpperCase(),
                                style: TextStyle(color: tg.accent),
                              ),
                            ),
                            title: Text(title),
                            subtitle: Text(
                              entry.account.userId,
                              style: TextStyle(
                                fontSize: 12,
                                color: accountAccent(entry.account.userId),
                              ),
                            ),
                            onTap: () =>
                                Navigator.of(context).pop(entry.ref.key),
                          );
                        },
                      ),
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('$e')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
