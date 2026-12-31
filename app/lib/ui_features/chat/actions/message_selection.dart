// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/timeline.dart';

/// Telegram Desktop's message-list multi-select rules, kept pure so the range
/// expansion is easy to regression-test without mounting a full chat page.

/// Only addressable messages with accessible content can be selected.
bool isSelectableMessage(ChatMessage message) =>
    message.eventId.isNotEmpty &&
    !message.retracted &&
    !message.security.decryptionFailed;

/// Selected messages a bulk XMPP pin may target.
///
/// Uses the same eligibility as the single-message menu: a non-retracted,
/// non-empty event id that resolves unambiguously to one stored row.
Future<List<String>> pinnableSelectionIds(
  List<ChatMessage> selected, {
  required Future<bool> Function(ChatMessage message) isUniqueTarget,
}) async {
  final ids = <String>[];
  for (final message in selected) {
    if (message.retracted || message.eventId.isEmpty) continue;
    if (await isUniqueTarget(message)) ids.add(message.eventId);
  }
  return ids;
}

/// Whether a bulk selection offers Pin and/or Unpin.
///
/// [pinnableIds] are selected ids that pass the same XMPP eligibility as the
/// single-message menu; [pinnedIds] is the current persisted set. Matrix
/// callers pass every selected id, preserving its previous bulk behaviour.
({bool canPin, bool canUnpin}) selectionPinAvailability({
  required Iterable<String> selectedIds,
  required Iterable<String> pinnableIds,
  required Set<String> pinnedIds,
}) {
  final selected = selectedIds.toSet();
  return (
    canPin: pinnableIds.any(
      (id) => selected.contains(id) && !pinnedIds.contains(id),
    ),
    canUnpin: selected.any(pinnedIds.contains),
  );
}

/// "Select up to this message": from the nearest selected row to the target
/// row, return every selectable message that is not selected yet, in transcript
/// order. Returns an empty list when the action is unavailable (target already
/// selected, no selected anchor, or the result would exceed [limit]).
List<ChatMessage> selectRangeUpTo(
  List<ChatMessage> ordered, {
  required Set<String> selected,
  required String targetId,
  int limit = 100,
}) {
  if (targetId.isEmpty || selected.isEmpty || selected.contains(targetId)) {
    return const <ChatMessage>[];
  }
  final targetIndex = ordered.indexWhere((m) => m.eventId == targetId);
  if (targetIndex < 0 || !isSelectableMessage(ordered[targetIndex])) {
    return const <ChatMessage>[];
  }
  int? nearest;
  for (var i = 0; i < ordered.length; i++) {
    final message = ordered[i];
    if (!selected.contains(message.eventId)) continue;
    if (nearest == null ||
        (i - targetIndex).abs() < (nearest - targetIndex).abs()) {
      nearest = i;
    }
  }
  if (nearest == null) return const <ChatMessage>[];
  final from = nearest < targetIndex ? nearest : targetIndex;
  final to = nearest < targetIndex ? targetIndex : nearest;
  final result = <ChatMessage>[];
  for (var i = from; i <= to; i++) {
    final message = ordered[i];
    if (!isSelectableMessage(message) || selected.contains(message.eventId)) {
      continue;
    }
    result.add(message);
    if (selected.length + result.length > limit) {
      return const <ChatMessage>[];
    }
  }
  return result;
}
