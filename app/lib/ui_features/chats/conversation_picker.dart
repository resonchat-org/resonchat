// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';
import 'package:resonchat/ui_features/list_search_field.dart';

Future<AccountChat?> pickConversation(
  BuildContext context, {
  String? accountId,
}) => showAdaptiveForm<AccountChat>(
  size: FormSize.large,
  context: context,
  builder: (_) => _ConversationPicker(accountId),
);

class _ConversationPicker extends ConsumerStatefulWidget {
  const _ConversationPicker(this.accountId);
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
    final chats = ref.watch(searchableChatsProvider).values.where((row) {
      if (widget.accountId != null && widget.accountId != row.account.id) {
        return false;
      }
      return query.isEmpty ||
          '${row.chat.conversationName} ${row.chat.id} ${row.account.userId}'
              .toLowerCase()
              .contains(query);
    }).toList();
    return AdaptiveDialog(
      scrollable: false,
      title: Text(l.selectConversation),
      content: SizedBox(
        width: 440,
        height: 380,
        child: Column(
          children: [
            ListSearchField(
              autofocus: true,
              hint: l.searchConversations,
              onChanged: (value) =>
                  setState(() => query = value.trim().toLowerCase()),
            ),
            Expanded(
              child: chats.isEmpty
                  ? Center(child: _empty())
                  : ListView.builder(
                      itemCount: chats.length,
                      itemBuilder: (context, index) {
                        final row = chats[index];
                        return ListTile(
                          leading: ChatAvatar(
                            row.ref,
                            isGroup: row.chat.isGroup,
                            title: row.chat.conversationName,
                            radius: 20,
                          ),
                          title: Text(
                            row.chat.conversationName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${row.account.userId} · ${row.chat.id}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => Navigator.pop(context, row),
                        );
                      },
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
    final archived = ref.watch(archivedChatsProvider);
    if (active.isLoading || archived.isLoading) {
      return const CircularProgressIndicator();
    }
    if (active.hasError || archived.hasError) {
      return TextButton(
        onPressed: () {
          if (active.hasError) ref.invalidate(chatsProvider);
          if (archived.hasError) ref.invalidate(archivedChatsProvider);
        },
        child: Text(l.retry),
      );
    }
    return Text(
      query.isEmpty ? l.noConversationsYet : l.noMatchingConversations,
    );
  }
}
