// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/widgets/list_search_field.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';

Future<AccountChat?> pickConversation(
  BuildContext context, {
  String? accountId,
  String? sharePreview,
}) => showAdaptiveForm<AccountChat>(
  size: FormSize.large,
  context: context,
  builder: (_) => _ConversationPicker(accountId, sharePreview),
);

Future<String?> pickForwardTarget(
  BuildContext context, {
  required int selectionCount,
  required String subtitle,
  String? matrixAccountId,
}) async {
  final l = context.l10n;
  final row = await showAdaptiveForm<AccountChat>(
    size: FormSize.large,
    context: context,
    builder: (_) => _ConversationPicker(
      matrixAccountId,
      subtitle,
      protocol: matrixAccountId == null ? ProtocolId.xmpp : ProtocolId.matrix,
      forwardTitle: selectionCount <= 1
          ? l.forward
          : l.selectedCount(selectionCount),
    ),
  );
  return row?.ref.key;
}

class _ConversationPicker extends ConsumerStatefulWidget {
  const _ConversationPicker(
    this.accountId,
    this.preview, {
    this.forwardTitle,
    this.protocol,
  });
  final ProtocolId? protocol;
  final String? preview;
  final String? forwardTitle;
  final String? accountId;

  @override
  ConsumerState<_ConversationPicker> createState() =>
      _ConversationPickerState();
}

class _ConversationPickerState extends ConsumerState<_ConversationPicker> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final preview = widget.preview;
    // Sharing and forwarding target the active inbox. History search also includes archives.
    final rows = preview == null
        ? ref.watch(searchableChatsProvider).values
        : ref.watch(chatsProvider).value ?? const <AccountChat>[];
    final chats = rows.where((row) {
      if (widget.protocol != null && widget.protocol != row.account.protocol) {
        return false;
      }
      if (widget.accountId != null && widget.accountId != row.account.id) {
        return false;
      }
      return query.isEmpty ||
          '${row.chat.conversationName} ${row.chat.id} ${row.account.label} ${row.account.userId}'
              .toLowerCase()
              .contains(query);
    }).toList();
    return AdaptiveDialog(
      scrollable: false,
      title: Text(
        widget.forwardTitle ??
            (preview == null ? l.selectConversation : l.shareTarget),
      ),
      actions: [
        if (preview != null)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
      ],
      content: SizedBox(
        width: 440,
        height: 380,
        child: Column(
          children: [
            ListSearchField(
              autofocus: preview == null,
              hint: l.searchConversations,
              onChanged: (value) =>
                  setState(() => query = value.trim().toLowerCase()),
            ),
            Expanded(
              child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  if (preview != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          preview,
                          maxLines: widget.forwardTitle == null ? 4 : null,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  if (chats.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: _empty()),
                    )
                  else
                    SliverList.builder(
                      itemCount: chats.length,
                      itemBuilder: (context, index) {
                        final row = chats[index];
                        return ConversationChoice(
                          row: row,
                          onTap: () => Navigator.pop(context, row),
                        );
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _empty() {
    final l = context.l10n;
    final active = ref.watch(chatsProvider);
    final archived = widget.preview == null
        ? ref.watch(archivedChatsProvider)
        : null;
    if (active.isLoading || archived?.isLoading == true) {
      return const CircularProgressIndicator();
    }
    if (active.hasError || archived?.hasError == true) {
      return TextButton(
        onPressed: () {
          if (active.hasError) ref.invalidate(chatsProvider);
          if (archived?.hasError == true) ref.invalidate(archivedChatsProvider);
        },
        child: Text(l.retry),
      );
    }
    return Text(
      query.isEmpty ? l.noConversationsYet : l.noMatchingConversations,
    );
  }
}

/// Keep the destination distinct from the local account used to send.
class ConversationChoice extends StatelessWidget {
  const ConversationChoice({super.key, required this.row, required this.onTap});
  final AccountChat row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final chat = row.chat;
    return ListTile(
      leading: ChatAvatar(
        row.ref,
        isGroup: chat.isGroup,
        title: chat.conversationName,
        radius: 20,
      ),
      title: Text(
        chat.conversationName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (chat.conversationName != chat.id)
            Text(chat.id, maxLines: 1, overflow: TextOverflow.ellipsis),
          AccountInlineLabel.forAccount(row.account),
        ],
      ),
      onTap: onTap,
    );
  }
}
