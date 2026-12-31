// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Floating group topic under the AppBar: tap for detail, dismiss only after
// opening the detail; dismissed text is stored so a later subject change
// brings the banner back.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

/// Each account remembers the last group topic dismissed in this conversation.
final _readTopicProvider = FutureProvider.autoDispose.family<String?, String>((
  ref,
  key,
) {
  final chat = localChat(key);
  return chat.db.conversationsDao.readTopic(chat.id);
});

Future<void> _markTopicRead(WidgetRef ref, String key, String topic) async {
  final chat = localChat(key);
  await chat.db.conversationsDao.setReadTopic(chat.id, topic);
  if (ref.context.mounted) ref.invalidate(_readTopicProvider(key));
}

/// Hover-style topic strip for group chats when the subject is non-empty and
/// not yet marked read for the current text.
class ChatTopicBanner extends ConsumerStatefulWidget {
  const ChatTopicBanner({
    super.key,
    required this.chatJid,
    required this.subject,
  });

  final String chatJid;
  final String subject;

  @override
  ConsumerState<ChatTopicBanner> createState() => _ChatTopicBannerState();
}

class _ChatTopicBannerState extends ConsumerState<ChatTopicBanner> {
  /// Subject text for which the detail sheet was opened (enables dismiss).
  String? _viewedSubject;

  String get _subject => widget.subject.trim();

  bool get _canDismiss => _viewedSubject != null && _viewedSubject == _subject;

  @override
  void didUpdateWidget(covariant ChatTopicBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatJid != widget.chatJid ||
        oldWidget.subject.trim() != _subject) {
      _viewedSubject = null;
    }
  }

  Future<void> _openDetail() async {
    final l10n = context.l10n;
    final subject = _subject;
    await showAdaptiveForm<void>(
      context: context,
      builder: (ctx) => AdaptiveDialog(
        title: Text(l10n.subjectHint),
        content: SelectableText(
          subject,
          style: Theme.of(ctx).textTheme.bodyLarge?.copyWith(
            height: 1.4,
            color: Theme.of(ctx).colorScheme.onSurface,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _viewedSubject = subject);
  }

  Future<void> _dismiss() async {
    if (!_canDismiss) return;
    await _markTopicRead(ref, widget.chatJid, _subject);
  }

  @override
  Widget build(BuildContext context) {
    final subject = _subject;
    if (subject.isEmpty) return const SizedBox.shrink();

    final read = ref.watch(_readTopicProvider(widget.chatJid));
    if (read.isLoading || read.value == subject) {
      return const SizedBox.shrink();
    }

    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Material(
      elevation: 0,
      borderRadius: BorderRadius.circular(AppDimens.cardRadius),
      color: scheme.surfaceContainerLow,
      child: InkWell(
        onTap: _openDetail,
        borderRadius: BorderRadius.circular(AppDimens.cardRadius),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.campaign_outlined, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  subject,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    height: 1.25,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
              if (_canDismiss) ...[
                const SizedBox(width: 4),
                Tooltip(
                  message: l10n.subjectDismiss,
                  child: InkWell(
                    onTap: _dismiss,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        Icons.close,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
