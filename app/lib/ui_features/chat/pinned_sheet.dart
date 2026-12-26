// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/timed_label.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';

/// Returns the selected message ID to the existing conversation.
class PinnedSheet extends ConsumerWidget {
  const PinnedSheet({super.key, required this.chatJid, required this.onUnpin});

  final String chatJid;
  final Future<void> Function(String id) onUnpin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final pins = ref.watch(pinnedIdsProvider(chatJid));
    final messages = ref.watch(messagesProvider(chatJid));
    final pinned = pins.value?.toSet() ?? const <String>{};
    final byId = {
      for (final message in messages.value ?? const <ChatMessage>[])
        if (!message.retracted && pinned.contains(message.eventId))
          message.eventId: message,
    };
    return AdaptiveDialog(
      scrollable: false,
      padding: EdgeInsets.zero,
      title: Text('${l.pinnedMessages} (${pinned.length})'),
      content: pins.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(child: Text(l.pinnedMessagesLoadFailed)),
        data: (ids) => ListView(
          shrinkWrap: true,
          children: [
            if (ids.isEmpty) ListTile(title: Text(l.noPinnedMessages)),
            for (final id in ids) _tile(context, id, byId[id]),
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, String id, ChatMessage? message) {
    final l = context.l10n;
    return Dismissible(
      key: ValueKey('pinned-$id'),
      direction: AppLayout.of(context) == AppLayout.desktop
          ? DismissDirection.none
          : DismissDirection.endToStart,
      background: Container(
        color: Theme.of(context).colorScheme.errorContainer,
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsetsDirectional.only(end: 20),
        child: const Icon(Icons.push_pin_outlined),
      ),
      confirmDismiss: (_) async {
        await onUnpin(id);
        // The database stream owns removal and ordering.
        return false;
      },
      child: ListTile(
        title: Text(
          message?.body ?? l.pinnedMessageUnavailable,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: message != null
            ? TimedLabel(
                message.sender,
                TimeOfDay.fromDateTime(message.timestamp).format(context),
              )
            : null,
        trailing: IconButton(
          icon: const Icon(Icons.push_pin_outlined),
          tooltip: l.unpin,
          onPressed: () => onUnpin(id),
        ),
        onTap: message != null ? () => Navigator.pop(context, id) : null,
      ),
    );
  }
}
