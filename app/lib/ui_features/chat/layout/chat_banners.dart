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
import 'package:resonchat/ui_core/theme/glass_surface.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chat/chat_viewmodel.dart';
import 'package:resonchat/ui_features/chat/layout/chat_status_banner.dart';
import 'package:resonchat/ui_features/chat/layout/chat_translation_banner.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';
import 'package:resonchat/ui_features/chat/message/loaded_reply_targets.dart';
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ChatTranslationBanner(chatKey: chat.key),
        PinnedMessageBanner(
          chatKey: chat.key,
          isMatrix: vm.isMatrix,
          isGroup: ui.isGroup,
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
class PinnedMessageBanner extends ConsumerWidget {
  const PinnedMessageBanner({
    super.key,
    required this.chatKey,
    required this.isMatrix,
    required this.isGroup,
    required this.onTap,
    this.glass = true,
  });

  final String chatKey;
  final bool isMatrix;
  final bool isGroup;
  final VoidCallback onTap;
  final bool glass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = ref.watch(pinnedIdsProvider(chatKey)).value;
    if (ids == null || ids.isEmpty) return const SizedBox.shrink();
    final count = ids.length;
    final pinned = ids.toSet();
    final messages =
        ref.watch(messagesProvider(chatKey)).value ?? const <ChatMessage>[];
    final message = messages
        .where((m) => !m.retracted && pinned.contains(m.eventId))
        .firstOrNull;
    final targets = LoadedReplyTargets.watch(
      ref,
      canViewRetracted: isMatrix,
      chatKey: chatKey,
      isGroup: isGroup,
      messages: messages,
    );
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final body = message == null
        ? ''
        : (targets?.pinnedBody(message, l10n.previewRetracted) ?? message.body)
              .trim();
    final preview = body.isNotEmpty
        ? body
        : message != null && message.mediaName.trim().isNotEmpty
        ? message.mediaName.trim()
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
