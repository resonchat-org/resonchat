// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/outgoing_timeline.dart';
import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/polls.dart';
import 'package:resonchat/protocols/matrix/room_activity.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

bool isVerificationEvent(mx.Event event) =>
    event.content['msgtype'] == 'm.key.verification.request' ||
    event.type.startsWith('m.key.verification.');

bool _isMessage(mx.Event event) =>
    (MatrixPoll.parse(event) != null ||
        event.type == mx.EventTypes.Message ||
        event.type == mx.EventTypes.Encrypted ||
        event.type == mx.EventTypes.Sticker) &&
    !isVerificationEvent(event);

bool _visible(mx.Event event) =>
    _isMessage(event) && event.relationshipType != mx.RelationshipTypes.edit;

String? matrixThreadRoot(mx.Event event) =>
    event.relationshipType == 'm.thread' ? event.relationshipEventId : null;

/// Strip the legacy plaintext quotation only on actual Matrix replies.
/// The original event retains the relation when an edit replaces its body.
String matrixBody(mx.Event event, [mx.Event? display]) =>
    MatrixPoll.parse(event)?.question ??
    (display ?? event).calcUnlocalizedBody(
      hideReply: event.inReplyToEventId() != null,
      hideEdit: true,
    );

({String name, String mime, String url, PreviewKind? kind}) _matrixMedia(
  mx.Event event,
) {
  final content = event.content;
  final file = content['file'];
  final info = content['info'];
  final url = file is Map ? file['url'] : content['url'];
  final kind = switch ((event.type, event.messageType)) {
    (mx.EventTypes.Sticker, _) => PreviewKind.sticker,
    (mx.EventTypes.Message, mx.MessageTypes.Image) => PreviewKind.image,
    (mx.EventTypes.Message, mx.MessageTypes.Video) => PreviewKind.video,
    (mx.EventTypes.Message, mx.MessageTypes.Audio) => PreviewKind.audio,
    (mx.EventTypes.Message, mx.MessageTypes.File) => PreviewKind.file,
    _ => null,
  };
  final filename = content['filename'];
  final name = filename is String && filename.trim().isNotEmpty
      ? filename
      : event.body;
  return (
    name: kind == null && url == null ? '' : name,
    mime: info is Map && info['mimetype'] is String
        ? info['mimetype'] as String
        : '',
    url: url is String ? url : '',
    kind: kind,
  );
}

/// Inbox and search refresh across rooms. The SDK's unsafe fallback starts a
/// profile request on every cache miss, even for chats that aren't open.
String matrixSenderName(mx.Event event) {
  final room = event.room;
  final state = room.getState(mx.EventTypes.RoomMember, event.senderId);
  final user = state?.asUser(room) ?? mx.User(event.senderId, room: room);
  return user.calcDisplayname();
}

MessagePreview matrixMessagePreview(mx.Event event) {
  final media = _matrixMedia(event);
  final isAttachment = media.kind != null;
  final message = _isMessage(event);
  final own = message && event.senderId == event.room.client.userID;
  return messagePreview(
    body: isAttachment ? event.body : matrixBody(event),
    own: own,
    senderName: message && !own && matrixDisplayPeer(event.room) == null
        ? matrixSenderName(event)
        : '',
    retracted: event.redacted,
    decryptionFailed: matrixMessageSecurity(event).decryptionFailed,
    attachment: media.kind,
    mediaName: isAttachment ? media.name : '',
    mediaUrl: isAttachment ? media.url : '',
    mediaMime: isAttachment ? media.mime : '',
  );
}

ChatMessage matrixMessage(
  mx.Event event,
  mx.Event display,
  String path, {
  Set<String> roots = const {},
  Set<String> readers = const {},
}) {
  final incoming = event.senderId != event.room.client.userID;
  final media = _matrixMedia(display);
  return ChatMessage(
    id: event.transactionId ?? event.eventId,
    conversationId: event.room.id,
    sender: event.senderId,
    eventId: event.eventId,
    serverId: event.status.isSynced ? event.eventId : '',
    body: matrixBody(event, display),
    isPoll: MatrixPoll.starts(event.type),
    timestamp: event.originServerTs,
    security: matrixMessageSecurity(display),
    incoming: incoming,
    readBy: readers,
    sendStatus: incoming
        ? MessageSendStatus.received
        : switch (event.status) {
            mx.EventStatus.error => MessageSendStatus.sendFailed,
            mx.EventStatus.sending => MessageSendStatus.waiting,
            _ =>
              readers.isEmpty
                  ? MessageSendStatus.send
                  : MessageSendStatus.sendDisplayed,
          },
    retracted: event.redacted,
    editedAt: event.eventId == display.eventId ? null : display.originServerTs,
    threadId:
        matrixThreadRoot(event) ??
        (roots.contains(event.eventId) ? event.eventId : ''),
    replyTo: event.inReplyToEventId(includingFallback: false) ?? '',
    mediaUrl: media.url,
    mediaName: media.kind == PreviewKind.sticker && media.url.isNotEmpty
        ? StickerMessageMeta(description: display.body).encode()
        : media.name,
    mediaMime: media.mime,
    localPath: path,
  );
}

/// Use the SDK's replacement validation and m.new_content projection for
/// history as well as the current bubble. Ignore redacted and unrelated edits.
List<mx.Event> previousMatrixVersions(
  mx.Event source,
  Iterable<mx.Event> changes,
) {
  final latest = source.applyEdits(changes);
  if (latest.eventId == source.eventId) return [];
  final previous =
      changes
          .where((event) => event.eventId != latest.eventId)
          .map((event) => source.applyEdits([event]))
          .where((event) => event.eventId != source.eventId)
          .toList()
        ..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
  return [source, ...previous];
}

/// Presents SDK events and paginated room history as conversation messages.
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
  final _roots = <String, mx.Event>{};

  Future<mx.Timeline> _load() async {
    if (_ticks.isClosed) throw StateError('Timeline closed');
    final current = _timeline;
    if (current != null) return current;
    return _loading ??= _open().whenComplete(() {
      _loading = null;
    });
  }

  Future<mx.Timeline> _open() async {
    final timeline = await room.getTimeline(onUpdate: refresh);
    try {
      if (_ticks.isClosed) throw StateError('Timeline closed');
      final paths = await session.store.db.downloadsDao.paths(id);
      if (_ticks.isClosed) throw StateError('Timeline closed');
      _paths.addAll(paths);
      return _timeline = timeline;
    } catch (_) {
      timeline.cancelSubscriptions();
      rethrow;
    }
  }

  Future<void> loadThread(String root) async {
    final mx.Timeline timeline;
    try {
      timeline = await _load();
    } catch (_) {
      // The message stream reports load failures. Thread prefetch is optional.
      return;
    }
    if (!identical(_timeline, timeline)) return;
    final id = mx.EventId(root);
    if (!_roots.containsKey(root) &&
        !timeline.events.any((e) => e.eventId == root)) {
      try {
        final event = await room.getEventById(id);
        if (identical(_timeline, timeline) &&
            event != null &&
            event.eventId == id) {
          _roots[root] = event;
        }
      } catch (_) {
        // History visibility may exclude the root but allow the replies.
      }
    }
    if (!identical(_timeline, timeline)) return;
    await timeline.fetchAggregatedEvents(id, 'm.thread');
    if (identical(_timeline, timeline)) refresh();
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

  void _release() {
    _timeline?.cancelSubscriptions();
    _timeline = null;
    _roots.clear();
  }

  void close() {
    _ticks.close();
    _release();
    _paths.clear();
  }

  void forgetMedia(Set<String> paths) {
    final count = _paths.length;
    _paths.removeWhere((_, path) => paths.contains(path));
    if (_paths.length != count) refresh();
  }

  void refresh() {
    if (!_ticks.isClosed) _ticks.add(null);
  }

  /// Keep a historical context separate from the live read marker.
  Future<List<ChatMessage>> contextFor(String anchor) async {
    final cached = await session.client.database.getEventList(room);
    final index = cached.indexWhere((e) => e.eventId == anchor);
    final events = index < 0
        ? (await room.getEventContext(mx.EventId(anchor)))?.events ??
              <mx.Event>[]
        : cached.sublist(
            (index - 10).clamp(0, index),
            (index + 11).clamp(0, cached.length),
          );
    final edits = matrixEdits(index < 0 ? events : cached);
    return [
      for (final e in events.reversed)
        if (_visible(e) && !e.redacted && !session.blocks.contains(e.senderId))
          matrixMessage(
            e,
            e.applyEdits(edits[e.eventId] ?? const []),
            _paths[e.eventId] ?? '',
          ),
    ];
  }

  @override
  Stream<List<ChatMessage>> watch() => outgoingTimeline(
    session.store.db,
    id,
    _watch<ChatMessage>((timeline) {
      final readers = matrixReaders(
        timeline.events,
        room,
        session.blocks.contains,
      );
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
              readers: readers[e.eventId] ?? const {},
            ),
      ];
    }),
    sender: session.client.userID ?? 'me',
  );

  @override
  Stream<List<RoomActivity>> watchRoomActivity() =>
      _watch<RoomActivity>((timeline) {
        if (matrixDisplayPeer(room) != null || room.isSpace) return [];
        final seen = <String>{};
        return [
          for (final event in timeline.events.reversed)
            if (event.stateKey != null && seen.add(event.eventId))
              ...matrixRoomActivity(event, blocked: session.blocks.contains),
        ]..sort((a, b) => a.at.compareTo(b.at));
      });

  Stream<List<T>> _watch<T>(List<T> Function(mx.Timeline) rows) async* {
    _watchers++;
    try {
      final timeline = await _load();
      yield rows(timeline);
      yield* _ticks.stream.map((_) => rows(timeline));
    } finally {
      if (--_watchers == 0) _release();
    }
  }

  @override
  Stream<MessagePreview?> watchPreview() => outgoingPreview(
    session.store.db,
    id,
    session.rooms.watchRooms(() {
      final last = session.room(id)?.lastEvent;
      return last == null ||
              session.blocks.contains(last.senderId) ||
              isPollUpdate(last.type) ||
              isVerificationEvent(last)
          ? null
          : matrixMessagePreview(last);
    }),
  );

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
  Future<PreviewAccess> previewAccess(
    ChatMessage message, {
    PreviewResource resource = PreviewResource.attachment,
  }) async {
    if (message.conversationId != id ||
        message.retracted ||
        session.blocks.contains(message.sender)) {
      return PreviewAccess.denied;
    }
    final current = session.room(id);
    if (current == null ||
        current.membership != mx.Membership.join ||
        current.isSpace) {
      return PreviewAccess.denied;
    }
    final peer = current.directChatMatrixID;
    if (peer != null &&
        (session.blocks.contains(peer) ||
            (message.sender != peer &&
                message.sender != session.account.userId))) {
      return PreviewAccess.denied;
    }
    if (!message.incoming &&
        message.sender == session.account.userId &&
        resource.allowsOwn(group: peer == null)) {
      return PreviewAccess.automatic;
    }
    if (current.joinRules != mx.JoinRules.invite) return PreviewAccess.manual;
    if (peer != null && matrixDisplayPeer(current) != peer) {
      return PreviewAccess.manual;
    }
    return PreviewAccess.automatic;
  }

  @override
  Future<void> download(ChatMessage message, {int? maxBytes}) async {
    if (message.conversationId != id) throw ArgumentError('Wrong room');
    if (maxBytes != null &&
        (maxBytes <= 0 || !await allowsAutomaticPreviews(message))) {
      return;
    }
    final revision = session.store.historyRevision;
    final event = await room.getEventById(mx.EventId(message.eventId));
    if (event == null || event.redacted || event.senderId != message.sender) {
      throw StateError('Attachment no longer available');
    }
    final client = session.client;
    if (maxBytes != null) {
      final info = event.content['info'];
      final size = info is Map ? info['size'] : null;
      if (size is int && size > maxBytes) throw DownloadTooLarge(size);
      if (client.contentScannerConfig != null) return;
    }
    final file = await event.downloadAndDecryptAttachment(
      // The SDK only caps thumbnail requests. Bound the original encrypted
      // stream as well, leaving decryption and integrity checking to the SDK.
      downloadCallback: maxBytes == null
          ? null
          : (uri) async {
              if (!(uri.isScheme('https') || uri.isScheme('http')) ||
                  uri.origin != client.homeserver?.origin ||
                  !await allowsAutomaticPreviews(message)) {
                throw StateError('Automatic download unavailable');
              }
              final request = http.Request('GET', uri)..followRedirects = false;
              request.headers['authorization'] = 'Bearer ${client.accessToken}';
              return readMediaResponse(
                await client.httpClient.send(request),
                maxBytes: maxBytes,
              );
            },
    );
    if (maxBytes != null && file.bytes.length > maxBytes) {
      throw DownloadTooLarge(file.bytes.length);
    }
    final path = await mediaStore.writeBytes(file.bytes, file.name);
    final retained = await session.store.attachDownload(
      id,
      event.eventId,
      path,
      revision,
      facts: MediaProbe.inspect(file.bytes),
    );
    if (retained == null) return;
    _paths[event.eventId] = retained;
    refresh();
  }

  /// Reads a locally cached image or downloads it first, returning its bytes.
  @override
  Future<Uint8List?> downloadImageBytes(ChatMessage message) async {
    if (message.conversationId != id) return null;
    var path = _paths[message.eventId] ?? message.localPath;
    if (path.isEmpty || !mediaStore.existsSync(path)) {
      await download(message);
      path = _paths[message.eventId] ?? '';
      if (path.isEmpty) {
        try {
          path =
              await session.store.db.downloadsDao.path((
                chat: id,
                event: message.eventId,
              )) ??
              '';
        } catch (_) {
          path = '';
        }
      }
    }
    if (path.isEmpty || !mediaStore.existsSync(path)) return null;
    return mediaStore.readBytes(path);
  }

  Future<mx.Event?> localEvent(ChatMessage message) async => (await _load())
      .events
      .where(
        (e) => e.eventId == message.eventId && e.senderId == message.sender,
      )
      .firstOrNull;

  @override
  Future<void> discardFailed(ChatMessage message) async {
    if (message.conversationId != id || message.incoming) return;
    final event = await localEvent(message);
    if (event != null && event.status == mx.EventStatus.error) {
      await event.cancelSend();
    }
  }

  @override
  Future<List<({String kind, String value, DateTime at})>> history(
    ChatMessage message,
  ) async {
    if (message.conversationId != id) return [];
    final e = await localEvent(message);
    if (e == null) return [];
    final timeline = await _load();
    return [
      if (message.editedAt != null)
        for (final old in previousMatrixVersions(
          e,
          e.aggregatedEvents(timeline, mx.RelationshipTypes.edit),
        ))
          (kind: 'edit', value: matrixBody(e, old), at: old.originServerTs),
      if (!message.incoming)
        for (final r in e.receipts)
          if (r.user.id != session.client.userID &&
              !session.blocks.contains(r.user.id))
            (kind: 'read', value: r.user.id.toString(), at: r.time),
    ];
  }

  Future<Iterable<mx.Event>> annotations(String target) async =>
      (await _load()).aggregatedEvents[target]?['m.annotation']?.where(
        (e) => !e.redacted && !session.blocks.contains(e.senderId),
      ) ??
      const [];
}

Map<String, List<mx.Event>> matrixEdits(Iterable<mx.Event> events) {
  final edits = <String, List<mx.Event>>{};
  for (final event in events) {
    if (event.relationshipType != mx.RelationshipTypes.edit) continue;
    final target = event.relationshipEventId;
    if (target != null) (edits[target] ??= []).add(event);
  }
  return edits;
}

/// SDK receipts point at a single event. Walk newest to oldest so a receipt
/// also applies to older messages, without comparing client clocks.
Map<String, Set<String>> matrixReaders(
  List<mx.Event> newestFirst,
  mx.Room room,
  bool Function(String) blocked,
) {
  final receipts = room.receiptState;
  final markers = <String, List<(String?, String)>>{};
  void index(String? scope, mx.LatestReceiptStateForTimeline? timeline) {
    if (timeline == null) return;
    for (final entry in timeline.otherUsers.entries) {
      if (entry.key == room.client.userID || blocked(entry.key)) continue;
      (markers[entry.value.eventId] ??= []).add((scope, entry.key));
    }
  }

  index(null, receipts.global);
  index('main', receipts.mainThread);
  receipts.byThread.forEach(index);
  final active = <String?, Set<String>>{};
  final result = <String, Set<String>>{};
  final cache = <String, Set<String>>{};
  for (final e in newestFirst) {
    for (final (scope, user)
        in markers[e.eventId] ?? const <(String?, String)>[]) {
      (active[scope] ??= {}).add(user);
      if (scope == null) {
        cache.clear();
      } else {
        cache.remove(scope);
      }
    }
    if (e.senderId != room.client.userID || active.isEmpty) continue;
    final thread = matrixThreadRoot(e) ?? 'main';
    final readers = cache[thread] ??= Set<String>.unmodifiable({
      ...?active[null],
      ...?active[thread],
    });
    if (readers.isNotEmpty) result[e.eventId] = readers;
  }
  return result;
}
