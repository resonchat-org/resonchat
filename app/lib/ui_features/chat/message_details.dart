// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';

String _status(AppLocalizations l, int value) => switch (value) {
  MessageSendStatus.send => l.deliverySent,
  MessageSendStatus.sendReceived => l.deliveryReceived,
  MessageSendStatus.sendDisplayed => l.deliveryRead,
  MessageSendStatus.sendFailed => l.messageNotDeliveredTitle,
  _ => l.deliveryPending,
};

Future<void> showMessageDetails(
  BuildContext context,
  String key,
  ChatMessage m,
) async {
  final timeline = timelineFor(key);
  final events = timeline is MatrixTimeline
      ? await timeline.history(m)
      : await localChat(key).db.messageHistory(int.parse(m.id));
  if (!context.mounted) return;
  final l = context.l10n;
  final date = DateFormat('yyyy-MM-dd HH:mm:ss');
  String stamp(DateTime at) => date.format(at.toLocal());
  await showAdaptivePanel<void>(
    context: context,
    size: FormSize.large,
    scrollable: false,
    title: l.details,
    builder: (ctx) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
      children: [
        ListTile(
          title: Text(m.incoming ? m.sender : l.you),
          subtitle: SelectableText(stamp(m.timestamp)),
          trailing: Text(m.security.label),
        ),
        if (!m.incoming)
          ListTile(
            title: Text(_status(l, m.sendStatus)),
            subtitle: m.deliveryError.isNotEmpty
                ? SelectableText(m.deliveryError)
                : m.sendStatus == MessageSendStatus.sendFailed
                ? Text(l.unknownReason)
                : null,
          ),
        for (final e in events.where((e) => e.kind != 'edit'))
          ListTile(
            title: Text(
              e.kind == 'read'
                  ? '${l.deliveryRead} · ${e.value}'
                  : _status(l, int.parse(e.value)),
            ),
            subtitle: Text(stamp(e.at)),
          ),
        if (m.editedAt != null &&
            !m.retracted &&
            !m.security.decryptionFailed) ...[
          const SizedBox(height: 12),
          Text(l.editHistory, style: Theme.of(ctx).textTheme.titleMedium),
          ListTile(
            title: SelectableText(m.body),
            subtitle: Text(stamp(m.editedAt!)),
          ),
          for (final e in events.reversed.where((e) => e.kind == 'edit'))
            ListTile(
              title: SelectableText(e.value),
              subtitle: Text(stamp(e.at)),
            ),
        ],
        if (m.eventId.isNotEmpty) SelectableText(m.eventId),
        if (m.serverId.isNotEmpty && m.serverId != m.eventId)
          SelectableText(m.serverId),
      ],
    ),
  );
}

Future<String?> failedMessageActions(
  BuildContext context,
  ChatMessage m,
  Rect anchor,
) {
  final l = context.l10n;
  final actions = {
    'retry': (Icons.refresh, l.retry),
    if (m.mediaName.isEmpty && m.localPath.isEmpty && m.mediaUrl.isEmpty)
      'edit': (Icons.edit_outlined, l.edit),
    'details': (Icons.info_outline, l.details),
    'delete': (Icons.delete_outline, l.deleteAction),
  };
  return pickOption(
    context,
    title: _status(l, m.sendStatus),
    globalAnchor: anchor,
    description: m.deliveryError.isEmpty ? null : m.deliveryError,
    options: actions.keys,
    label: (key) => actions[key]!.$2,
    leading: (key) => Icon(actions[key]!.$1),
  );
}

Future<String?> editFailedText(BuildContext context, String initial) {
  var text = initial;
  return showAdaptiveForm<String>(
    context: context,
    builder: (ctx) => AdaptiveDialog(
      title: Text(ctx.l10n.edit),
      content: TextFormField(
        autofocus: true,
        initialValue: initial,
        maxLines: 5,
        onChanged: (v) => text = v,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(ctx.l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            if (text.trim().isNotEmpty) Navigator.pop(ctx, text.trim());
          },
          child: Text(ctx.l10n.retry),
        ),
      ],
    ),
  );
}

class OutboxBanner extends StatelessWidget {
  const OutboxBanner({super.key, required this.chatKey, required this.onRetry});
  final String chatKey;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) {
    final local = localChat(chatKey);
    return StreamBuilder<String?>(
      stream: local.db.watchMetaValue(Outbox.key(local.id)),
      builder: (ctx, snapshot) {
        final l = ctx.l10n;
        final List<Map<String, dynamic>> entries;
        try {
          entries = Outbox.decode(snapshot.data);
        } on FormatException {
          return ListTile(
            leading: const Icon(Icons.error_outline),
            title: Text(l.outbox),
          );
        }
        if (entries.isEmpty) return const SizedBox.shrink();
        return ListTile(
          dense: true,
          leading: const Icon(Icons.outbox_outlined),
          title: Text(
            '${l.outbox} (${entries.length}) · ${entries.first['text']}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(l.outboxWaiting),
          trailing: IconButton(
            tooltip: l.retry,
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
          ),
          onTap: () => showAdaptivePanel<void>(
            context: ctx,
            size: FormSize.large,
            scrollable: false,
            title: l.outbox,
            builder: (sheet) => ListView(
              shrinkWrap: true,
              children: [
                for (final e in entries)
                  ListTile(
                    title: Text(
                      e['text'],
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(e['track']?.toString() ?? 'Matrix'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
