// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/protocols/matrix/avatar.dart';
import 'package:resonchat/protocols/matrix/notify_settings.dart';
import 'package:resonchat/protocols/matrix/polls.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';

/// Projects joined Matrix rooms into the inbox and search results.
class MatrixConversations implements ConversationService {
  MatrixConversations(this.session);
  final MatrixSession session;
  MatrixRooms get rooms => session.rooms;
  mx.Client get client => session.client;

  @override
  Future<Uint8List?> cachedAvatar(String id) => matrixThumbnail(
    session,
    matrixConversationAvatar(session.room(id)),
    cacheOnly: true,
  );

  @override
  Future<bool?> sendsEncrypted(String id) async {
    final room = session.room(id);
    if (room == null ||
        room.membership != mx.Membership.join ||
        room.isSpace ||
        !room.canSendDefaultMessages ||
        session.blocks.contains(room.directChatMatrixID)) {
      return null;
    }
    return room.encrypted;
  }

  final _archived = <String, DateTime>{};
  Future<void> restorePreferences() async {
    final stored = await session.store.archivedRooms();
    _archived
      ..clear()
      ..addAll(stored);
  }

  ChatNotifyMode notifyMode(mx.Room room) => switch (room.pushRuleState) {
    mx.PushRuleState.dontNotify => ChatNotifyMode.never,
    mx.PushRuleState.mentionsOnly => ChatNotifyMode.highlights,
    _ => ChatNotifyMode.all,
  };

  bool _hidden(mx.Room room) =>
      _archived[room.id]?.isBefore(room.latestEventReceivedTime) == false;
  @override
  Stream<List<Conversation>> watch({required bool archived}) =>
      rooms.watchRooms(
        () => [
          for (final room in rooms.joined)
            if (_hidden(room) == archived)
              Conversation(
                id: room.id,
                conversationName: rooms.displayName(room),
                lastActivity: room.latestEventReceivedTime,
                isGroup: matrixDisplayPeer(room) == null,
                pinned: room.isFavourite,
                archived: archived,
                canEncrypt: room.encrypted,
                unreadCount: room.notificationCount,
                unreadMentions: room.highlightCount,
                notifyMode: notifyMode(room),
              ),
        ],
      );
  @override
  Future<void> pin(String id, bool pinned) =>
      rooms.room(id).setFavourite(pinned);
  @override
  Future<void> setNotifyMode(String id, ChatNotifyMode mode) =>
      MatrixNotifySettings(rooms.room(id)).save(mode);
  @override
  Future<void> archive(String id) async {
    final at = rooms.room(id).latestEventReceivedTime;
    await session.store.setArchived(id, at);
    _archived[id] = at;
    session.refresh();
  }

  @override
  Future<void> setUnread(String id, bool unread) =>
      rooms.room(id).markUnread(unread);

  @override
  Future<void> restore(String id) async {
    if (!_archived.containsKey(id)) return;
    await session.store.setArchived(id, null);
    _archived.remove(id);
    session.refresh();
  }

  @override
  Stream<List<MessageMatch>> search(
    String needle, {
    String? conversationId,
    HistoryFilter filter = noFilter,
  }) {
    final query = needle.trim().toLowerCase();
    if (query.isEmpty && filter == noFilter) return Stream.value([]);
    return rooms.watchRooms(() => rooms.joined.toList()).asyncMap((
      joined,
    ) async {
      final result = <MessageMatch>[];
      for (final room in joined) {
        if (conversationId != null && room.id != conversationId) continue;
        final events = await client.database.getEventList(room);
        final edits = matrixEdits(events);
        for (final event in events) {
          if (session.blocks.contains(event.senderId) ||
              event.redacted ||
              isVerificationEvent(event) ||
              (event.type != mx.EventTypes.Message &&
                  MatrixPoll.parse(event) == null) ||
              event.relationshipType == mx.RelationshipTypes.edit) {
            continue;
          }
          final body = matrixBody(
            event,
            event.applyEdits(edits[event.eventId] ?? const []),
          );
          if (!body.toLowerCase().contains(query)) continue;
          final type = event.messageType;
          final info = event.content['info'];
          final mime = info is Map ? info['mimetype'] : null;
          final fallback = switch (type) {
            mx.MessageTypes.Audio => 'audio/',
            mx.MessageTypes.Video => 'video/',
            mx.MessageTypes.Image => 'image/',
            _ => '',
          };
          if (!filter.matches(
            author: filter.sender.isEmpty
                ? event.senderId
                : '${event.senderId} ${matrixSenderName(event)}',
            time: event.originServerTs,
            body: body,
            mime: mime is String ? mime : fallback,
            attached: fallback.isNotEmpty || type == mx.MessageTypes.File,
          )) {
            continue;
          }
          result.add(
            MessageMatch(
              ref: rooms.refFor(room.id),
              anchor: event.eventId,
              body: body,
              timestamp: event.originServerTs,
              incoming: event.senderId != client.userID,
            ),
          );
        }
      }
      result.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      return filter.allMatches ? result : result.take(200).toList();
    });
  }
}
