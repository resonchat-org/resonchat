// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/link_preview.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/link_previews.dart';
import 'package:resonchat/ui_core/widgets/adaptive_image.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';

class MessageLinkPreview extends ConsumerStatefulWidget {
  MessageLinkPreview({
    required this.chat,
    required this.message,
    required this.url,
  }) : super(key: ValueKey((chat, message.id, message.sender, url)));
  final ChatRef chat;
  final ChatMessage message;
  final String url;

  @override
  ConsumerState<MessageLinkPreview> createState() => _MessageLinkPreviewState();
}

class _MessageLinkPreviewState extends ConsumerState<MessageLinkPreview> {
  bool _manual = false;

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(
      linkPreviewProvider((
        chat: widget.chat,
        message: widget.message,
        url: widget.url,
        manual: _manual,
      )),
    );
    final data = result.asData?.value;
    if (data?.manual == true) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          icon: const Icon(Icons.link, size: 18),
          label: Text(context.l10n.loadLinkPreview),
          onPressed: () => setState(() => _manual = true),
        ),
      );
    }
    if (data?.card case final card?) return LinkPreviewCard(card: card);
    return const SizedBox.shrink();
  }
}

class LinkPreviewCard extends StatelessWidget {
  const LinkPreviewCard({super.key, required this.card});
  final LinkPreview card;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final host = Uri.parse(card.url).host;
    final bytes = thumbnailBytes(card.thumbnail);
    final title = card.displayTitle;
    final description = card.displayDescription;
    final radius = BorderRadius.circular(10);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 3),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: () => activateMessageLink(context, card.url),
          child: Container(
            width: 292,
            padding: const EdgeInsets.all(10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        host,
                        textDirection: TextDirection.ltr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.primary,
                        ),
                      ),
                      if (title.isNotEmpty)
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: scheme.onSurface,
                          ),
                        ),
                      if (description.isNotEmpty && description != title)
                        Text(
                          description,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (bytes != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: AdaptiveImage(
                        bytes,
                        width: 60,
                        height: 60,
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
