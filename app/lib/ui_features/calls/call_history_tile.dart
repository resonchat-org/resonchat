// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/call_history.dart';
import 'package:resonchat/ui_core/widgets/timed_label.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';

String formatCallDuration(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, "0")}';

String callOutcome(AppLocalizations l, CallEndReason? why, bool incoming) =>
    switch (why) {
      CallEndReason.relayFailed => l.callRelayFailed,
      CallEndReason.network => l.callNetwork,
      CallEndReason.noFocus => l.callNoFocus,
      CallEndReason.authentication => l.callAuthentication,
      CallEndReason.identity => l.callIdentity,
      CallEndReason.noRelay => l.callNoRelay,
      CallEndReason.permission => l.callPermissionDenied,
      CallEndReason.failed => l.callFailed,
      CallEndReason.elsewhere => l.callElsewhere,
      CallEndReason.rejected => l.callRejected,
      CallEndReason.busy => l.callBusy,
      _ => incoming ? l.callMissed : l.callUnanswered,
    };

class CallHistoryTile extends ConsumerWidget {
  const CallHistoryTile(
    this.entry, {
    super.key,
    required this.chatKey,
    required this.group,
  });
  final CallHistoryEntry entry;
  final String chatKey;
  final bool group;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ChatRef.tryParse(chatKey);
    final action = chat == null ? null : ref.watch(callEntryProvider(chat));
    final date = entry.date;
    final incoming = entry.incoming;
    final l = context.l10n;
    final duration = entry.duration;
    final title = duration == null
        ? (entry.reason == CallEndReason.normal && !incoming
              ? l.callCancelled
              : callOutcome(l, entry.reason, incoming))
        : entry.video
        ? l.callVideo
        : l.callVoice;
    final time =
        '${MaterialLocalizations.of(context).formatShortDate(date)} ${TimeOfDay.fromDateTime(date).format(context)}';
    final avatar = Icon(
      incoming ? Icons.call_received : Icons.call_made,
      size: 16,
    );
    final label = TimedLabel(
      title,
      time,
      duration: duration == null ? null : formatCallDuration(duration),
      center: true,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Center(
        child: action == null || !action.available
            ? Chip(avatar: avatar, label: label)
            : ActionChip(
                avatar: avatar,
                label: label,
                tooltip: action.label(l, group: group, callback: true),
                onPressed: () =>
                    action.dial(context, group: group, confirm: true),
              ),
      ),
    );
  }
}
