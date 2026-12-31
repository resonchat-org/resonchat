// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart'
    show PrivateRoute;
import 'package:resonchat/ui_features/chat/message/reply_quote.dart'
    show splitLeadingQuote;

typedef _Snapshot = ({
  String chatKey,
  bool isGroup,
  List<ChatMessage> messages,
});

// The full timeline list identifies a snapshot, even inside a filtered thread.
// Drop the index once the last transcript or pin preview leaves that snapshot.
final _loadedReplyTargets = Provider.autoDispose
    .family<LoadedReplyTargets, _Snapshot>(
      (_, snapshot) => LoadedReplyTargets._(snapshot),
    );

/// Unlike navigation, XMPP previews need one unambiguous loaded target.
class LoadedReplyTargets {
  LoadedReplyTargets._(_Snapshot snapshot)
    : _conversation = ChatRef.tryParse(snapshot.chatKey)?.conversationId,
      _group = snapshot.isGroup,
      _messages = snapshot.messages;

  static LoadedReplyTargets? watch(
    WidgetRef ref, {
    required bool canViewRetracted,
    required String chatKey,
    required bool isGroup,
    required List<ChatMessage> messages,
  }) {
    if (canViewRetracted) return null;
    return ref.watch(
      _loadedReplyTargets((
        chatKey: chatKey,
        isGroup: isGroup,
        messages: messages,
      )),
    );
  }

  final String? _conversation;
  final bool _group;
  final List<ChatMessage> _messages;
  late final _targets = _index();

  bool _inScope(ChatMessage message) {
    if (message.conversationId.isEmpty ||
        message.conversationId != _conversation) {
      return false;
    }
    final recipient = message.privateRecipient;
    if (recipient == null) return !_group || message.publicRoomMessage;
    return _group &&
        !message.publicRoomMessage &&
        recipient.verified &&
        recipient.room == _conversation;
  }

  Map<(RoomRecipient?, String), ChatMessage?> _index() {
    final targets = <(RoomRecipient?, String), ChatMessage?>{};
    void add(String id, ChatMessage message) {
      if (id.isEmpty) return;
      targets.update((message.privateRecipient, id), (previous) {
        // Keep a collision ambiguous even if more aliases follow.
        if (previous == null || identical(previous, message)) return previous;
        // Only a stable local row id can identify another copy of this row.
        final rowId = int.tryParse(message.id);
        if (previous.id != message.id ||
            rowId == null ||
            rowId <= 0 ||
            rowId.toString() != message.id ||
            previous.retracted != message.retracted) {
          return null;
        }
        return previous;
      }, ifAbsent: () => message);
    }

    for (final message in _messages) {
      if (!_inScope(message)) continue;
      add(message.eventId, message);
      if (message.serverId != message.eventId) add(message.serverId, message);
    }
    return targets;
  }

  /// A non-null clean body, including an empty one, replaces the raw reply.
  ({ChatMessage target, String? cleanBody})? resolve(ChatMessage reply) {
    if (reply.replyTo.isEmpty ||
        reply.forwardBody.trim().isNotEmpty ||
        !_inScope(reply)) {
      return null;
    }
    final target = _targets[(reply.privateRecipient, reply.replyTo)];
    if (target == null) return null;
    return (
      target: target,
      cleanBody: target.retracted
          ? splitLeadingQuote(reply.body)?.body ?? reply.body
          : null,
    );
  }

  String pinnedBody(ChatMessage message, String retractedLabel) {
    final body = resolve(message)?.cleanBody;
    if (body == null) return message.body;
    if (body.trim().isNotEmpty) return body;
    return message.mediaName.trim().isNotEmpty
        ? message.mediaName
        : retractedLabel;
  }
}
