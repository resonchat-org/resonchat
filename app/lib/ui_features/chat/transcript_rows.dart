// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Flat transcript rows shared by [ChatMessageList] and scroll jumps.
//
// Rows are ascending (oldest → newest). [ChatMessageList] uses a reverse
// ListView and maps `length - 1 - i`, so index 0 in the ListView is newest.
// Scroll helpers take these ascending indices and map them to offsets.

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/call_history.dart';
import 'package:resonchat/ui_features/chats/unread.dart';

/// One slot in the chat transcript [ListView].
enum TranscriptRowKind { loadingOlder, date, unread, call, activity, message }

/// Lightweight row descriptor — no widgets, safe to rebuild every frame.
class TranscriptRow {
  const TranscriptRow._(
    this.kind, {
    this.message,
    this.date,
    this.call,
    this.activity,
  });

  const TranscriptRow.loadingOlder() : this._(TranscriptRowKind.loadingOlder);

  const TranscriptRow.date(DateTime day)
    : this._(TranscriptRowKind.date, date: day);

  const TranscriptRow.unread() : this._(TranscriptRowKind.unread);

  const TranscriptRow.message(ChatMessage m)
    : this._(TranscriptRowKind.message, message: m);

  const TranscriptRow.call(CallHistoryEntry entry)
    : this._(TranscriptRowKind.call, call: entry);

  const TranscriptRow.activity(RoomActivity entry)
    : this._(TranscriptRowKind.activity, activity: entry);

  final RoomActivity? activity;
  final CallHistoryEntry? call;
  final TranscriptRowKind kind;
  final ChatMessage? message;
  final DateTime? date;
}

/// Same shape as [ChatMessageList]: spinner, then per message date → unread → body.
List<TranscriptRow> buildTranscriptRows(
  List<ChatMessage> messages, {
  List<CallHistoryEntry> history = const [],
  List<RoomActivity> activities = const [],
  DateTime? readAt,
  int unreadCount = 0,
  bool loadingOlder = false,
}) {
  final rows = <TranscriptRow>[
    if (loadingOlder) const TranscriptRow.loadingOlder(),
  ];
  if (messages.isEmpty && history.isEmpty && activities.isEmpty) return rows;

  final firstUnread = firstUnreadId(messages, readAt, unreadCount: unreadCount);
  var unreadMarked = firstUnread == null;
  DateTime? lastDay;

  void markDay(DateTime timestamp) {
    final day = DateTime(timestamp.year, timestamp.month, timestamp.day);
    if (lastDay == null || day != lastDay) {
      rows.add(TranscriptRow.date(timestamp));
      lastDay = day;
    }
  }

  var callIndex = 0, activityIndex = 0;
  void appendEvents([DateTime? before]) {
    while (callIndex < history.length || activityIndex < activities.length) {
      final isCall =
          activityIndex >= activities.length ||
          callIndex < history.length &&
              history[callIndex].date.isBefore(activities[activityIndex].at);
      final date = isCall
          ? history[callIndex].date
          : activities[activityIndex].at;
      if (before != null && !date.isBefore(before)) return;
      markDay(date);
      rows.add(
        isCall
            ? TranscriptRow.call(history[callIndex++])
            : TranscriptRow.activity(activities[activityIndex++]),
      );
    }
  }

  for (final m in messages) {
    appendEvents(m.timestamp);
    markDay(m.timestamp);
    if (!unreadMarked && matchesUnreadAnchor(m, firstUnread)) {
      rows.add(const TranscriptRow.unread());
      unreadMarked = true;
    }
    rows.add(TranscriptRow.message(m));
  }
  appendEvents();
  return rows;
}

/// Index of the message row matching [anchor], or null.
int? focusRowIndexIn(List<TranscriptRow> rows, String anchor) {
  if (anchor.isEmpty) return null;
  for (var i = 0; i < rows.length; i++) {
    final m = rows[i].message;
    if (m != null && matchesFocusAnchor(m, anchor)) return i;
  }
  return null;
}

/// Index of the unread divider row, or null.
int? unreadDividerIndexIn(List<TranscriptRow> rows) {
  for (var i = 0; i < rows.length; i++) {
    if (rows[i].kind == TranscriptRowKind.unread) return i;
  }
  return null;
}
