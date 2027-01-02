// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/batch_submission.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/widgets/list_search_field.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';

/// Multi-select pins the session at selection, including across account filters.
typedef ConversationSelection = ({
  AccountChat? single,
  List<SendTarget> multiple,
});

SendTarget? bindTarget(WidgetRef ref, AccountChat row) {
  final session = ref.read(accountHubProvider).session(row.account.id);
  if (session == null ||
      session.account.id != row.account.id ||
      !session.account.enabled ||
      session.account.protocol != row.account.protocol ||
      session.account.userId != row.account.userId) {
    return null;
  }
  return (row: row, session: session);
}

Future<AccountChat?> pickConversation(
  BuildContext context, {
  String? accountId,
}) async => (await pickTargets(context, accountId: accountId))?.single;

Future<ConversationSelection?> pickTargets(
  BuildContext context, {
  String? accountId,
  String? preview,
  String? forwardTitle,
  ProtocolId? protocol,
}) => showAdaptiveForm<ConversationSelection>(
  size: FormSize.large,
  context: context,
  builder: (_) => _ConversationPicker(
    accountId,
    preview,
    protocol: protocol,
    forwardTitle: forwardTitle,
  ),
);

Future<ConversationSelection?> pickForwardTargets(
  BuildContext context, {
  required int selectionCount,
  required String subtitle,
  String? matrixAccountId,
}) {
  final l = context.l10n;
  return pickTargets(
    context,
    accountId: matrixAccountId,
    preview: subtitle,
    protocol: matrixAccountId == null ? ProtocolId.xmpp : ProtocolId.matrix,
    forwardTitle: selectionCount <= 1
        ? l.forward
        : l.selectedCount(selectionCount),
  );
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
  bool multiple = false;
  final selected = <ChatRef, SendTarget>{};

  void _pick(AccountChat row) {
    if (!multiple) {
      Navigator.pop<ConversationSelection>(context, (
        single: row,
        multiple: const [],
      ));
      return;
    }
    final chat = row.ref;
    if (selected.containsKey(chat)) {
      setState(() => selected.remove(chat));
      return;
    }
    final target = bindTarget(ref, row);
    if (target == null) {
      AppNotice.of(context).error(context.l10n.shareTargetUnavailable);
      return;
    }
    setState(() => selected[chat] = target);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final preview = widget.preview;
    // Sharing and forwarding target the active inbox. History search also includes archives.
    final rows = preview == null
        ? ref.watch(searchableChatsProvider).values
        : ref.watch(chatsProvider).value ?? const <AccountChat>[];
    final protocol = widget.protocol;
    final chats = rows.where((row) {
      if (protocol != null && protocol != row.account.protocol) {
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
        multiple
            ? l.selectedCount(selected.length)
            : widget.forwardTitle ??
                  (preview == null ? l.selectConversation : l.shareTarget),
      ),
      actions: [
        if (preview != null)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
        if (multiple)
          FilledButton(
            onPressed: selected.isEmpty
                ? null
                : () => Navigator.pop<ConversationSelection>(context, (
                    single: null,
                    multiple: selected.values.toList(growable: false),
                  )),
            child: Text(l.nextAction),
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
                  if (preview != null)
                    SliverToBoxAdapter(
                      child: SwitchListTile(
                        title: Text(l.shareMultiple),
                        value: multiple,
                        onChanged: (value) => setState(() {
                          multiple = value;
                          selected.clear();
                        }),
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
                          key: ValueKey(row.ref),
                          row: row,
                          selected: multiple
                              ? selected.containsKey(row.ref)
                              : null,
                          onTap: () => _pick(row),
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
  const ConversationChoice({
    super.key,
    required this.row,
    required this.onTap,
    this.selected,
    this.trailing,
  });
  final AccountChat row;
  final VoidCallback? onTap;
  final bool? selected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final chat = row.chat;
    final tile = ListTile(
      enabled: selected == null || onTap != null,
      selected: selected ?? false,
      trailing: selected == null
          ? trailing
          : Icon(selected! ? Icons.check_box : Icons.check_box_outline_blank),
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
    return selected == null ? tile : Semantics(checked: selected, child: tile);
  }
}
