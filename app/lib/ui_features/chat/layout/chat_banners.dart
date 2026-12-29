// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/glass_surface.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chat/chat_viewmodel.dart';
import 'package:resonchat/ui_features/chat/layout/chat_status_banner.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';
import 'package:resonchat/ui_features/chat/xmpp/chat_subscription_banner.dart';
import 'package:resonchat/ui_features/security/xmpp/track_dialogs.dart';

class ChatBanners extends ConsumerWidget {
  const ChatBanners({
    super.key,
    required this.chat,
    required this.onPinned,
    required this.onProfile,
    this.topic,
  });
  final ChatRef chat;
  final Future<void> Function() onPinned;
  final Future<void> Function() onProfile;
  final Widget? topic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.watch(chatViewModelProvider(chat.key).notifier);
    final ui = ref.watch(chatViewModelProvider(chat.key));
    final desktop = AppLayout.isDesktop;
    final topicBanner = topic;
    final pinnedIds =
        ref.watch(pinnedIdsProvider(chat.key)).value ?? const <String>[];
    ChatMessage? pinnedPreview;
    if (pinnedIds.isNotEmpty) {
      final messages = ref.watch(messagesProvider(chat.key));
      for (final message in messages.value ?? const <ChatMessage>[]) {
        if (!message.retracted && pinnedIds.contains(message.eventId)) {
          pinnedPreview = message;
          break;
        }
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (pinnedIds.isNotEmpty)
          _PinnedMessageBanner(
            count: pinnedIds.length,
            body: pinnedPreview?.body.trim().isNotEmpty == true
                ? pinnedPreview!.body.trim()
                : pinnedPreview?.mediaName.isNotEmpty == true
                ? pinnedPreview!.mediaName
                : null,
            onTap: () => unawaited(onPinned()),
            glass: !desktop,
          ),
        if (vm.isMatrix && ui.isGroup) CallButton.groupBanner(chat),
        // Rooms are not roster contacts — no subscription banner.
        if (vm.xmpp != null && !ui.isGroup)
          ChatSubscriptionBanner(chatJid: chat.key),
        if (!ui.isGroup)
          ChatPinnedStatusBanner(
            chatJid: chat.key,
            onTap: () => unawaited(onProfile()),
          ),
        if (ui.advice != null)
          TrackAdviceBanner(
            advice: ui.advice!,
            onSwitch: vm.xmpp!.adoptAdvice,
            onDismiss: vm.xmpp!.dismissAdvice,
          ),
        if (topicBanner != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: topicBanner,
          ),
      ],
    );
  }
}

/// Nagram-style pinned-message capsule: glass strip with an accent bar.
class _PinnedMessageBanner extends StatelessWidget {
  const _PinnedMessageBanner({
    required this.count,
    required this.body,
    required this.onTap,
    this.glass = true,
  });

  final int count;
  final String? body;
  final VoidCallback onTap;
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final preview = (body ?? '').trim().isNotEmpty
        ? body!.trim()
        : l10n.pinnedMessageUnavailable;
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 32,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        l10n.pinnedMessages,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (count > 1) ...[
                      const SizedBox(width: 6),
                      Badge(
                        label: Text('$count'),
                        backgroundColor: scheme.secondaryContainer,
                        textColor: scheme.onSecondaryContainer,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurface,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            Icons.push_pin_outlined,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
    final card = glass
        ? GlassPanel(
            radius: 22,
            fill: glassFillColor(scheme),
            child: InkWell(onTap: onTap, child: content),
          )
        : Material(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: InkWell(onTap: onTap, child: content),
          );
    return Padding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 4), child: card);
  }
}

/// Inline transient notice shown above the composer.
///
/// A fixed [SnackBar] is laid out by the [Scaffold] at the bottom of the body
/// and does not avoid the floating input island, so it covers the composer it
/// is warning about. This banner lives in the body column above the island, so
/// it can never hide the field, and is dismissed by hand or by its timer.
class ChatNoticeBanner extends StatelessWidget {
  const ChatNoticeBanner({
    super.key,
    required this.message,
    required this.onDismiss,
    this.onDetails,
  });

  final String message;
  final VoidCallback onDismiss;
  final VoidCallback? onDetails;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    return Material(
      color: tg.danger.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 18, color: tg.danger),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: Theme.of(context).colorScheme.onSurface),
              ),
            ),
            if (onDetails != null)
              TextButton(onPressed: onDetails, child: Text(l10n.details)),
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 18),
              tooltip: l10n.close,
              color: tg.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}
