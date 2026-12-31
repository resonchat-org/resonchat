// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The unread boundary in a conversation.
//
// Everything here is about one decision: where exactly does "you have read up
// to here" end? It is tempting to use the unread *count* — 3 unread means the
// divider goes above the third-from-last message — but the count is a number of
// arrivals, not a position, and it is wrong in ways that are invisible until
// the wrong line is drawn:
//
//   * A MAM import can add old messages at any time, so the count and the
//     position drift apart.
//   * A message that could not be decrypted still counts as unread, but it
//     renders as a system row rather than a bubble, so "three rows above the
//     divider" is not the third-from-last bubble.
//   * Reading on another device moves the boundary without changing any count
//     we can see.
//
// So the boundary is a timestamp — the read marker — and the divider goes above
// the first message after it. That is derived from what actually happened rather
// than from a tally. When the count says unread but the marker finds nothing
// (same-second races; never-read chats), we fall back to the trailing unread
// incoming messages so the jump button still has a target.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';

/// Stable key for the unread divider target (stanza id, or `__row_<id>`).
String unreadAnchorOf(ChatMessage m) => m.anchor;

/// True when [m] is the message the unread divider sits above.
bool matchesUnreadAnchor(ChatMessage m, String? anchor) {
  if (anchor == null) return false;
  return unreadAnchorOf(m) == anchor;
}

/// True when [m] is the deep-link / forward focus target identified by [anchor].
///
/// Accepts [unreadAnchorOf] keys and room stanza-ids (group forwards jump by
/// the MUC-assigned id, which may differ from the stored origin-id).
bool matchesFocusAnchor(ChatMessage m, String? anchor) {
  if (anchor == null || anchor.isEmpty) return false;
  if (matchesUnreadAnchor(m, anchor)) return true;
  return messageMatchesReplyId(m, anchor);
}

/// True when [m] is the XEP-0461 target identified by [replyId].
///
/// Matches origin-id ([ChatMessage.stanzaId]) or the room-assigned stanza-id
/// (monocles / Conversations also accept serverMsgId / remoteMsgId / uuid).
bool messageMatchesReplyId(ChatMessage m, String replyId) {
  if (replyId.isEmpty) return false;
  return m.addresses(replyId);
}

/// The id of the first *incoming* message that was unread at [readAt], or null.
///
/// Null when everything here was already read, or when the read marker is
/// newer than every message we hold (read on another device), or when the only
/// messages after the marker are ones we sent ourselves.
///
/// When [unreadCount] is positive but the marker alone finds no boundary
/// (same-second insert vs `last_read_at`), falls back to the oldest of the
/// trailing unread *incoming* messages so the FAB / open-scroll still work.
String? firstUnreadId(
  List<ChatMessage> messages,
  DateTime? readAt, {
  int? readId,
  int unreadCount = 0,
}) {
  if (readAt != null) {
    for (final m in messages) {
      // Only an incoming message can be unread. Our own message written after
      // the marker is not something the user has failed to read, and anchoring
      // the divider on it puts the line above a bubble we just sent.
      if (!m.incoming || m.silentHistory) continue;
      if (m.timestamp.isAfter(readAt) ||
          (readId != null &&
              m.timestamp.isAtSameMomentAs(readAt) &&
              (int.tryParse(m.id) ?? 0) > readId)) {
        return unreadAnchorOf(m);
      }
    }
  }
  if (unreadCount <= 0) return null;

  var remaining = unreadCount;
  ChatMessage? anchor;
  for (var i = messages.length - 1; i >= 0; i--) {
    if (!messages[i].incoming || messages[i].silentHistory) continue;
    anchor = messages[i];
    remaining--;
    if (remaining <= 0) break;
  }
  return anchor == null ? null : unreadAnchorOf(anchor);
}

/// The row drawn between the read and unread parts of a conversation.
class UnreadDivider extends StatelessWidget {
  const UnreadDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          const Expanded(child: Divider()),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                context.l10n.unreadMessages,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.primary,
                ),
              ),
            ),
          ),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }
}
