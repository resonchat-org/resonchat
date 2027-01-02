// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_features/chat/message/message_security.dart';

String messageDeliveryLabel(AppLocalizations l, int value) => switch (value) {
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
  final events = await timelineFor(key).history(m);
  if (!context.mounted) return;
  await showAdaptivePanel<void>(
    context: context,
    size: FormSize.large,
    scrollable: false,
    title: context.l10n.details,
    builder: (_) => MessageDetails(message: m, events: events),
  );
}

class MessageDetails extends StatelessWidget {
  const MessageDetails({
    super.key,
    required this.message,
    required this.events,
  });
  final ChatMessage message;
  final List<({String kind, String value, DateTime at})> events;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final date = DateFormat('yyyy-MM-dd HH:mm:ss');
    final time = DateFormat('HH:mm:ss');
    final sent = m.timestamp.toLocal();
    int? latestStatus;
    final delivery = <({String label, String? reader, DateTime at})>[];
    for (final e in events) {
      if (e.kind == 'read') {
        delivery.add((label: l.deliveryRead, reader: e.value, at: e.at));
      } else if (e.kind == 'status') {
        final status = int.tryParse(e.value);
        if (status == null) continue;
        latestStatus = status;
        delivery.add((
          label: messageDeliveryLabel(l, status),
          reader: null,
          at: e.at,
        ));
      }
    }
    final edits =
        m.editedAt != null && !m.retracted && !m.security.decryptionFailed
        ? [
            (value: m.body, at: m.editedAt!),
            for (final e in events.reversed.where((e) => e.kind == 'edit'))
              (value: e.value, at: e.at),
          ]
        : <({String value, DateTime at})>[];
    final ids = {m.eventId, m.serverId}..remove('');
    Widget event(String value, DateTime at, {String? reader}) {
      final local = at.toLocal();
      final stamp = DateUtils.isSameDay(sent, local)
          ? time.format(local)
          : date.format(local);
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: value,
                  child: SelectionArea(
                    child: Text(
                      value.replaceAll(RegExp(r'[\r\n]+'), ' '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ),
                if (reader != null && reader.isNotEmpty)
                  SelectableText(reader, style: secondary),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            fit: FlexFit.loose,
            child: Tooltip(
              message: date.format(local),
              child: Text(
                stamp,
                style: secondary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      );
    }

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                m.incoming ? m.sender : l.you,
                style: theme.textTheme.titleSmall,
              ),
            ),
            Tooltip(
              message: m.security.tooltip(l),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MessageSecurityIcon(
                    m.security,
                    size: 13,
                    color: m.security.decryptionFailed
                        ? colors.error
                        : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(m.security.label, style: theme.textTheme.labelMedium),
                ],
              ),
            ),
          ],
        ),
        SelectableText(date.format(sent), style: secondary),
        if (!m.incoming && latestStatus != m.sendStatus)
          Text(
            messageDeliveryLabel(l, m.sendStatus),
            style: theme.textTheme.labelMedium,
          ),
        if (!m.incoming &&
            (m.deliveryError.isNotEmpty ||
                m.sendStatus == MessageSendStatus.sendFailed))
          SelectableText(
            m.deliveryError.isEmpty ? l.unknownReason : m.deliveryError,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
          ),
      ],
    );
    return CustomScrollView(
      shrinkWrap: true,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(child: header),
              SliverList.builder(
                itemCount: delivery.length,
                itemBuilder: (_, i) {
                  final e = delivery[i];
                  return event(e.label, e.at, reader: e.reader);
                },
              ),
              if (edits.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      l.editHistory,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: edits.length,
                  itemBuilder: (_, i) {
                    final e = edits[i];
                    return event(e.value, e.at);
                  },
                ),
              ],
              for (final id in ids)
                SliverToBoxAdapter(child: SelectableText(id, style: secondary)),
            ],
          ),
        ),
      ],
    );
  }
}

Future<String?> failedMessageActions(
  BuildContext context,
  ChatMessage m,
  Rect anchor,
) {
  final l = context.l10n;
  final actions = {
    'retry': (Icons.refresh, l.retry),
    if (m.queueToken == null &&
        m.mediaName.isEmpty &&
        m.localPath.isEmpty &&
        m.mediaUrl.isEmpty)
      'edit': (Icons.edit_outlined, l.edit),
    if (m.queueToken == null) 'details': (Icons.info_outline, l.details),
    'delete': (Icons.delete_outline, l.deleteAction),
  };
  return pickOption(
    context,
    title: messageDeliveryLabel(l, m.sendStatus),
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
