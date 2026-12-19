// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Pinned presence status above a 1:1 transcript (monocles
// `pinned_status_message`). Updates live with the contact's presence.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/theme.dart';

class ChatPinnedStatusBanner extends ConsumerWidget {
  const ChatPinnedStatusBanner({
    super.key,
    required this.chatJid,
    required this.onTap,
  });

  final String chatJid;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(pinnedStatusEnabledProvider).value ?? true;
    if (!enabled) return const SizedBox.shrink();
    final presence = ref.watch(contactPresenceProvider(chatJid)).value;
    final status = presence?.status?.trim() ?? '';
    if (status.isEmpty) return const SizedBox.shrink();
    final tg = context.appColors;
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
          onTap: onTap,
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}
