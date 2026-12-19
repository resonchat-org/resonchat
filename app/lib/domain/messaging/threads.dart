// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

/// New random thread id (UUID v4 style, no extra package).
String newThreadId() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String h(int b) => b.toRadixString(16).padLeft(2, '0');
  final s = bytes.map(h).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-'
      '${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

/// Monocles `forkNullThread`: in a MUC, if [targetThreadId] is empty, adopt
/// the thread of any message that replies to [targetReplyId].
///
/// Returns the adopted thread id, or null when nothing was found (caller should
/// [newThreadId]).
String? forkNullThreadId({
  required bool isGroup,
  required String targetThreadId,
  required String targetReplyId,
  required Iterable<({String replyTo, String threadId})> messages,
}) {
  if (targetThreadId.isNotEmpty) return targetThreadId;
  if (!isGroup || targetReplyId.isEmpty) return null;
  for (final m in messages) {
    if (m.replyTo == targetReplyId && m.threadId.isNotEmpty) {
      return m.threadId;
    }
  }
  return null;
}

/// Whether [messageThreadId] should stay visible when the list is locked to
/// [lockedThreadId]. Reply targets listed in [extraIds] (by stanza/room id)
/// are kept so the quote card still has a parent row.
bool messageVisibleInLockedThread({
  required String messageThreadId,
  required String lockedThreadId,
  required String stanzaId,
  required String roomStanzaId,
  required Set<String> extraIds,
}) {
  if (lockedThreadId.isEmpty) return true;
  if (messageThreadId == lockedThreadId) return true;
  if (stanzaId.isNotEmpty && extraIds.contains(stanzaId)) return true;
  if (roomStanzaId.isNotEmpty && extraIds.contains(roomStanzaId)) return true;
  return false;
}
