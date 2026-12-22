// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Pinned presence status above a 1:1 transcript (monocles
// `pinned_status_message`). Updates live with the contact's presence.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

/// Remembers the status text the user dismissed; a later status change shows
/// the banner again (monocles `statusMessageHidden`).
class PinnedStatusDismissal {
  String? _hidden;

  bool isHidden(String status) =>
      status.trim().isNotEmpty && _hidden == status.trim();

  void dismiss(String status) => _hidden = status.trim();
}

class ChatPinnedStatusBanner extends ConsumerStatefulWidget {
  const ChatPinnedStatusBanner({
    super.key,
    required this.chatJid,
    required this.onTap,
  });

  final String chatJid;
  final VoidCallback onTap;

  @override
  ConsumerState<ChatPinnedStatusBanner> createState() =>
      _ChatPinnedStatusBannerState();
}

class _ChatPinnedStatusBannerState
    extends ConsumerState<ChatPinnedStatusBanner> {
  final _dismissal = PinnedStatusDismissal();

  @override
  Widget build(BuildContext context) {
    final enabled = ref.watch(pinnedStatusEnabledProvider).value ?? true;
    if (!enabled) return const SizedBox.shrink();
    final presence = ref.watch(contactPresenceProvider(widget.chatJid)).value;
    final status = presence?.status?.trim() ?? '';
    if (status.isEmpty || _dismissal.isHidden(status)) {
      return const SizedBox.shrink();
    }
    final tg = context.appColors;
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
      child: Material(
        elevation: 2,
        shadowColor: Colors.black26,
        borderRadius: BorderRadius.circular(12),
        color: Color.alphaBlend(
          tg.textPrimary.withValues(alpha: 0.06),
          tg.pageBackground,
        ),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: tg.separator),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 17, color: tg.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.25,
                      color: tg.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Tooltip(
                  message: l10n.close,
                  child: InkWell(
                    onTap: () => setState(() => _dismissal.dismiss(status)),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        Icons.close,
                        size: 16,
                        color: tg.textSecondary,
                      ),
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
