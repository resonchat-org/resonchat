// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_features/chat/timeline/transcript_rows.dart';

/// Handles the loading, empty and error states of a conversation. The page
/// keeps the same transcript snapshot for scrolling and message actions.
class ChatTranscript extends ConsumerWidget {
  const ChatTranscript({
    super.key,
    required this.chatKey,
    required this.messages,
    required this.resolve,
    required this.listBuilder,
    this.topic,
    this.scrollButton,
  });

  final String chatKey;
  final AsyncValue<List<ChatMessage>> messages;
  final Transcript Function(List<ChatMessage>) resolve;
  final Widget Function(
    Transcript transcript,
    Map<String, BubbleTranslation> incoming,
    Map<String, String> originals,
  )
  listBuilder;
  final Widget? topic;
  final Widget? scrollButton;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        messages.when(
          data: (list) {
            final transcript = resolve(list);
            if (transcript.rows.isEmpty) {
              return ExpressiveEmptyState(
                icon: Icons.chat_bubble_outline,
                title: context.l10n.noMessagesYet,
                showCard: true,
              );
            }
            final rows =
                ref.watch(messageTranslationsProvider(chatKey)).value ??
                const [];
            final uiLang = Localizations.localeOf(context).languageCode;
            final originals = <String, String>{};
            final byId = <String, List<TranslationDisplayRow>>{};
            for (final row in rows) {
              if (row.lang == kLocalOriginalLang) {
                if (row.body.trim().isNotEmpty) {
                  originals[row.stanzaId] = row.body;
                }
                continue;
              }
              byId.putIfAbsent(row.stanzaId, () => []).add((
                lang: row.lang,
                text: row.body,
                engine: row.engine,
                by: row.by,
              ));
            }
            final shown = <String, BubbleTranslation>{};
            for (final entry in byId.entries) {
              final match = translationMatchingUi(entry.value, uiLang);
              if (match == null) continue;
              // Direct (by empty): engine only. Peertrans: engine(nick).
              shown[entry.key] = BubbleTranslation(
                text: match.text,
                engine: match.engine,
                source: match.by,
              );
            }
            return listBuilder(transcript, shown, originals);
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                '$e',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
        if (topic case final banner?)
          Positioned(
            top: AppDimens.bannerTopGap,
            left: 10,
            right: 10,
            child: banner,
          ),
        if (scrollButton case final button?)
          Positioned(right: 16, bottom: 12, child: button),
        if (AppLayout.isDesktop) const Positioned.fill(child: NoticeOutlet()),
      ],
    );
  }
}

class ChatScrollButton extends StatelessWidget {
  const ChatScrollButton({
    super.key,
    required this.returning,
    required this.hasUnreadDivider,
    required this.onReturn,
    required this.onUnread,
    required this.onLatest,
  });

  final bool returning;
  final bool hasUnreadDivider;
  final VoidCallback onReturn;
  final VoidCallback onUnread;
  final VoidCallback onLatest;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final background = returning
        ? scheme.secondaryContainer
        : hasUnreadDivider
        ? scheme.primary
        : scheme.surfaceContainerHigh;
    final foreground = returning
        ? scheme.onSecondaryContainer
        : hasUnreadDivider
        ? scheme.onPrimary
        : scheme.primary;
    final label = returning
        ? l10n.returnToPreviousPosition
        : hasUnreadDivider
        ? l10n.jumpToFirstUnread
        : l10n.scrollToLatest;
    final key = returning
        ? 'scroll-to-previous'
        : hasUnreadDivider
        ? 'scroll-to-unread'
        : 'scroll-to-latest';
    return Tooltip(
      key: ValueKey(key),
      message: label,
      child: Material(
        color: background,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          label: label,
          child: InkWell(
            onTap: returning
                ? onReturn
                : hasUnreadDivider
                ? onUnread
                : onLatest,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(
                returning
                    ? Icons.undo
                    : hasUnreadDivider
                    ? Icons.keyboard_double_arrow_up
                    : Icons.keyboard_arrow_down,
                size: 20,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
