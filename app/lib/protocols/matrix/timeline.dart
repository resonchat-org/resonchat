// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/session.dart';

ChatMessage matrixMessage(mx.Event event, mx.Event display, String path) {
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
    serverId: event.eventId,
    body: display.body,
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
    replyTo: event.inReplyToEventId() ?? '',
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
      _loading ??= room.getTimeline(onUpdate: _emit).then((value) {
        if (_ticks.isClosed) value.cancelSubscriptions();
        return _timeline = value;
      });
  void close() {
    _timeline?.cancelSubscriptions();
    _ticks.close();
  }

  void _emit() {
    if (!_ticks.isClosed) _ticks.add(null);
  }

  @override
  Stream<List<ChatMessage>> watch() async* {
    _watchers++;
    try {
      final timeline = await _load();
      List<ChatMessage> rows() => [
        for (final e in timeline.events.reversed)
          if ((e.type == mx.EventTypes.Message ||
                  e.type == mx.EventTypes.Encrypted ||
                  e.type == mx.EventTypes.Sticker) &&
              e.relationshipType != 'm.replace')
            matrixMessage(
              e,
              e.getDisplayEvent(timeline),
              _paths[e.eventId] ?? '',
            ),
      ];
      yield rows();
      yield* _ticks.stream.map((_) => rows());
    } finally {
      if (--_watchers == 0) {
        _timeline?.cancelSubscriptions();
        _timeline = null;
        _loading = null;
      }
    }
  }

  @override
  Stream<String?> watchPreview() async* {
    yield session.room(id)?.lastEvent?.body;
    yield* session.roomChanges
        .map((_) => session.room(id)?.lastEvent?.body)
        .distinct();
  }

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
    _emit();
  }

  Future<Iterable<mx.Event>> annotations(String target) async =>
      (await _load()).aggregatedEvents[target]?['m.annotation']?.where(
        (e) => !e.redacted,
      ) ??
      const [];
}
