// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';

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
    return AdaptiveDialog(
      scrollable: false,
      padding: EdgeInsets.zero,
      title: Text(count <= 1 ? l10n.forward : l10n.selectedCount(count)),
      content: FractionallySizedBox(
        heightFactor: .7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
                        itemCount: list.length,
                        itemBuilder: (context, i) {
                          final entry = list[i];
                          final chat = entry.chat;
                          final title = chat.conversationName;
                          return ListTile(
                            leading: ChatAvatar(
                              entry.ref,
                              isGroup: chat.isGroup,
                              title: title,
                              radius: 20,
                            ),
                            title: Text(title),
                            subtitle: Row(
                              children: [
                                AccountDot(entry.account.id),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    entry.account.userId,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall,
                                  ),
                                ),
                              ],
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
