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
import 'package:resonchat/persistence/account/call_history.dart';
import 'package:resonchat/ui_features/chats/unread.dart';

/// A provider emission replaces its list. Compare these inputs by identity
/// so unrelated page rebuilds can reuse the entire transcript.
typedef TranscriptSource = ({
  List<ChatMessage> messages,
  String? thread,
  List<CallHistoryEntry> history,
  List<RoomActivity> activities,
  DateTime? readAt,
  int unreadCount,
  bool loadingOlder,
});

/// A single snapshot for painting, reply previews and scroll targets.
class Transcript {
  Transcript(this.source, this.messages, {this.readId});

  final TranscriptSource source;
  final int? readId;
  final List<ChatMessage> messages;

  late final rows = buildTranscriptRows(
    messages,
    history: source.history,
    activities: source.activities,
    readAt: source.readAt,
    readId: readId,
    unreadCount: source.unreadCount,
    loadingOlder: source.loadingOlder,
  );

  late final unreadIndex = unreadDividerIndexIn(rows);
  late final quotedById = _indexQuotes();

  /// Convert reverse-list indices without including prefetch rows, notices,
  /// or messages outside the current thread.
  Iterable<ChatMessage> messagesInViewport(List<int> indices) sync* {
    for (final index in indices) {
      if (index < 0 || index >= rows.length) return;
      final message = rows[rows.length - 1 - index].message;
      if (message != null) yield message;
    }
  }

  /// At the true end only, include messages with no row of their own. A
  /// locked thread still advances the conversation cursor, never a separate
  /// thread cursor, and cannot acknowledge a newer hidden thread.
  ChatMessage? readThrough(({bool atEnd, List<int> indices}) viewport) {
    if (viewport.indices.isEmpty) return null;
    if (viewport.atEnd && source.thread == null) {
      return source.messages.lastOrNull;
    }
    return messagesInViewport(viewport.indices).firstOrNull;
  }

  Map<String, ChatMessage> _indexQuotes() {
    final quotes = <String, ChatMessage>{};
    final sources = source.thread == null
        ? messages
        : source.messages.followedBy(messages);
    for (final m in sources) {
      if (m.eventId.isNotEmpty) quotes[m.eventId] = m;
      if (m.serverId.isNotEmpty) quotes[m.serverId] = m;
    }
    return quotes;
  }

  ({int? index, int count}) locate(String? focus) => (
    index: focus == null ? unreadIndex : focusRowIndexIn(rows, focus),
    count: rows.length,
  );

  /// Resolve on tap so plain quotes don't require a text index or a scan for
  /// every bubble. A repeated phrase alone cannot identify the original.
  String replyAnchor(ChatMessage reply, String quote) {
    final id = reply.replyTo;
    if (!reply.incoming ||
        quote.isEmpty ||
        (id.isNotEmpty && quotedById.containsKey(id))) {
      return id;
    }
    final text = _quoteText(quote);
    if (text.isEmpty) return id;
    String? match;
    for (final earlier in messages) {
      if (earlier.id == reply.id) return match ?? id;
      if (earlier.retracted || earlier.security.decryptionFailed) continue;
      if (_quoteText(earlier.body) != text) continue;
      if (match != null) return id;
      match = earlier.anchor;
    }
    return id;
  }

  // Quoting clients can trim each line and change the line endings.
  static String _quoteText(String body) => body.contains('\n')
      ? body.trim().split('\n').map((line) => line.trim()).join('\n')
      : body.trim();

  /// Search hits and replies can point outside the currently open thread.
  ChatMessage? messageForFocus(String anchor) {
    final index = focusRowIndexIn(rows, anchor);
    if (index != null) return rows[index].message;
    if (source.thread == null) return null;
    for (final m in source.messages) {
      if (matchesFocusAnchor(m, anchor)) return m;
    }
    return null;
  }

  // Use reverse-list indices for both sides of Flutter's child lookup.
  // Identical membership events can share a timestamp and have no server id.
  late final _index = _indexRows();

  ({List<Object> keys, Map<Object, int> indices}) _indexRows() {
    final indices = <Object, int>{};
    final duplicates = <Object, int>{};
    final keys = List<Object>.generate(rows.length, (index) {
      final id = rows[rows.length - 1 - index].identity;
      final key = indices.containsKey(id)
          ? (id, duplicates.update(id, (n) => n + 1, ifAbsent: () => 1))
          : id;
      indices[key] = index;
      return key;
    });
    return (keys: keys, indices: indices);
  }

  Object keyAt(int index) => _index.keys[index];
  int? indexOf(Object key) => _index.indices[key];
}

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

  Object get identity => switch (kind) {
    TranscriptRowKind.message => (kind, message!.id),
    TranscriptRowKind.call => (kind, call!.id),
    TranscriptRowKind.date => (kind, date!),
    TranscriptRowKind.activity => (
      activity!.kind,
      activity!.at,
      activity!.name,
      activity!.value,
    ),
    TranscriptRowKind.unread || TranscriptRowKind.loadingOlder => kind,
  };
}

/// Same shape as [ChatMessageList]: spinner, then per message date → unread → body.
List<TranscriptRow> buildTranscriptRows(
  List<ChatMessage> messages, {
  List<CallHistoryEntry> history = const [],
  List<RoomActivity> activities = const [],
  DateTime? readAt,
  int? readId,
  int unreadCount = 0,
  bool loadingOlder = false,
}) {
  final rows = <TranscriptRow>[
    if (loadingOlder) const TranscriptRow.loadingOlder(),
  ];
  if (messages.isEmpty && history.isEmpty && activities.isEmpty) return rows;

  final firstUnread = firstUnreadId(
    messages,
    readAt,
    readId: readId,
    unreadCount: unreadCount,
  );
  var unreadMarked = firstUnread == null;
  DateTime? lastDay;

  void markDay(DateTime timestamp) {
    final day = DateTime(timestamp.year, timestamp.month, timestamp.day);
    if (lastDay == null || day != lastDay) {
      rows.add(TranscriptRow.date(day));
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
