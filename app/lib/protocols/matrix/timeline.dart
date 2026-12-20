// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/session.dart';

bool isVerificationEvent(mx.Event event) =>
    event.content['msgtype'] == 'm.key.verification.request' ||
    event.type.startsWith('m.key.verification.');

bool _visible(mx.Event event) =>
    (event.type == mx.EventTypes.Message ||
        event.type == mx.EventTypes.Encrypted ||
        event.type == mx.EventTypes.Sticker) &&
    !isVerificationEvent(event) &&
    event.relationshipType != mx.RelationshipTypes.edit;

String? matrixThreadRoot(mx.Event event) =>
    event.relationshipType == 'm.thread' ? event.relationshipEventId : null;

/// Strip the legacy plaintext quotation only on actual Matrix replies.
/// The original event retains the relation when an edit replaces its body.
String matrixBody(mx.Event event, [mx.Event? display]) =>
    (display ?? event).calcUnlocalizedBody(
      hideReply: event.inReplyToEventId() != null,
      hideEdit: true,
    );

ChatMessage matrixMessage(
  mx.Event event,
  mx.Event display,
  String path, {
  Set<String> roots = const {},
}) {
  final incoming = event.senderId != event.room.client.userID;
  final content = display.content;
  final file = content['file'];
  final info = content['info'];
  final url = file is Map ? file['url'] : content['url'];
  return ChatMessage(
    id: event.transactionId ?? event.eventId,
    conversationId: event.room.id,
    sender: event.senderId,
    eventId: event.eventId,
    serverId: event.status.isSynced ? event.eventId : '',
    body: matrixBody(event, display),
    timestamp: event.originServerTs,
    security: matrixMessageSecurity(display),
    incoming: incoming,
    sendStatus: incoming
        ? MessageSendStatus.received
        : switch (event.status) {
            mx.EventStatus.error => MessageSendStatus.sendFailed,
            mx.EventStatus.sending => MessageSendStatus.waiting,
            _ => MessageSendStatus.send,
          },
    retracted: event.redacted,
    editedAt: event.eventId == display.eventId ? null : display.originServerTs,
    threadId:
        matrixThreadRoot(event) ??
        (roots.contains(event.eventId) ? event.eventId : ''),
    replyTo: event.inReplyToEventId(includingFallback: false) ?? '',
    mediaUrl: url is String ? url : '',
    mediaName: url == null ? '' : display.body,
    mediaMime: info is Map && info['mimetype'] is String
        ? info['mimetype'] as String
        : '',
    localPath: path,
  );
}

class MatrixTimeline implements Timeline {
  MatrixTimeline(this.session, this.id);
  final MatrixSession session;
  final String id;
  mx.Room get room => session.rooms.room(id);
  int _watchers = 0;
  Future<mx.Timeline>? _loading;
  mx.Timeline? _timeline;
  final _ticks = StreamController<void>.broadcast();
  final _paths = <String, String>{};
  Future<mx.Timeline> _load() =>
      _loading ??= room.getTimeline(onUpdate: refresh).then((value) {
        if (_ticks.isClosed) value.cancelSubscriptions();
        return _timeline = value;
      });
  final _roots = <String, mx.Event>{};

  Future<void> loadThread(String root) async {
    final timeline = await _load();
    if (!identical(_timeline, timeline)) return;
    final id = mx.EventId(root);
    if (!_roots.containsKey(root) &&
        !timeline.events.any((e) => e.eventId == root)) {
      try {
        final event = await room.getEventById(id);
        if (!identical(_timeline, timeline)) return;
        if (event != null && event.eventId == id) _roots[root] = event;
      } catch (_) {
        // History visibility may exclude the root but allow the replies.
      }
    }
    await timeline.fetchAggregatedEvents(id, 'm.thread');
    refresh();
  }

  Iterable<mx.Event> _related(String root) =>
      _timeline?.aggregatedEvents[mx.EventId(root)]?['m.thread'] ??
      const <mx.Event>[];

  // Relations fetched outside the current history page belong only in the
  // thread view. Prefer the live timeline copy for edits and redactions.
  List<ChatMessage> threadMessages(String root, List<ChatMessage> messages) {
    final timeline = _timeline;
    final rows = {
      for (final m in messages)
        if (m.eventId == root || m.threadId == root) m.eventId: m,
    };
    if (timeline != null) {
      for (final event in [?_roots[root], ..._related(root)]) {
        if (!_visible(event) || session.blocks.contains(event.senderId)) {
          continue;
        }
        rows.putIfAbsent(
          event.eventId,
          () => matrixMessage(
            event,
            event.getDisplayEvent(timeline),
            _paths[event.eventId] ?? '',
            roots: {root},
          ),
        );
      }
    }
    final first = rows.remove(root);
    final replies = rows.values.toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return [?first, ...replies];
  }

  mx.EventId lastThreadEvent(String root) {
    mx.Event? last;
    for (final event in _related(root)) {
      if (event.status.isSynced &&
          !event.redacted &&
          (last == null || event.originServerTs.isAfter(last.originServerTs))) {
        last = event;
      }
    }
    return mx.EventId(last?.eventId ?? root);
  }

  void close() {
    _timeline?.cancelSubscriptions();
    _ticks.close();
  }

  void refresh() {
    if (!_ticks.isClosed) _ticks.add(null);
  }

  @override
  Stream<List<ChatMessage>> watch() async* {
    _watchers++;
    try {
      final timeline = await _load();
      List<ChatMessage> rows() {
        final roots = timeline.events
            .map(matrixThreadRoot)
            .whereType<String>()
            .toSet();
        return [
          for (final e in timeline.events.reversed)
            if (_visible(e) && !session.blocks.contains(e.senderId))
              matrixMessage(
                e,
                e.getDisplayEvent(timeline),
                _paths[e.eventId] ?? '',
                roots: roots,
              ),
        ];
      }

      yield rows();
      yield* _ticks.stream.map((_) => rows());
    } finally {
      if (--_watchers == 0) {
        _timeline?.cancelSubscriptions();
        _timeline = null;
        _roots.clear();
        _loading = null;
      }
    }
  }

  @override
  Stream<String?> watchPreview() => session.rooms.watchRooms(() {
    final last = session.room(id)?.lastEvent;
    return last == null ||
            session.blocks.contains(last.senderId) ||
            isVerificationEvent(last)
        ? null
        : matrixBody(last);
  }).distinct();

  @override
  Future<int?> loadHistory() async =>
      (await loadOlder(end: DateTime.now())).count;
  @override
  Future<HistoryPage> loadOlder({
    required DateTime end,
    String? beforeId,
  }) async {
    final t = await _load();
    final count = t.events.length;
    if (t.canRequestHistory) await t.requestHistory();
    return (
      count: t.events.length - count,
      complete: !t.canRequestHistory,
      first: t.events.lastOrNull?.eventId,
    );
  }

  @override
  Future<bool> olderHistoryExhausted() async =>
      !(await _load()).canRequestHistory;
  @override
  Future<void> setOlderHistoryExhausted(bool exhausted) async {}
  @override
  Future<bool> allowAutoDownload(ChatMessage message, int maxBytes) async =>
      false;
  @override
  Future<void> download(ChatMessage message, {int? maxBytes}) async {
    if (message.conversationId != id) throw ArgumentError('Wrong room');
    final event = await room.getEventById(mx.EventId(message.eventId));
    final file = await event!.downloadAndDecryptAttachment();
    if (maxBytes != null && file.bytes.length > maxBytes) {
      throw StateError('File too large');
    }
    _paths[event.eventId] = await mediaStore.writeBytes(file.bytes, file.name);
    refresh();
  }

  Future<Iterable<mx.Event>> annotations(String target) async =>
      (await _load()).aggregatedEvents[target]?['m.annotation']?.where(
        (e) => !e.redacted && !session.blocks.contains(e.senderId),
      ) ??
      const [];
}
