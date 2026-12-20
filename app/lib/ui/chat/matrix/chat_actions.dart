// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui/chat/chat_ui_state.dart';
import 'package:resonchat/ui/chat/matrix/room_presentation.dart';

class MatrixChatActions {
  MatrixChatActions(this.session, this.conversationId);
  final MatrixSession session;
  final String conversationId;
  String get accountId => session.account.id;

  ChatUiState project(ChatUiState current) {
    final room = session.room(conversationId);
    if (room == null) return current;
    return current.copyWith(
      isGroup: !room.isDirectChat,
      canModerate: room.canRedact,
      room: MatrixRoomPresentation(session, room),
      mucNick: session.account.userId,
      peerTyping:
          room.typingUsers.any(
            (user) =>
                user.id != session.account.userId &&
                !session.blocks.contains(user.id),
          )
          ? TypingState.composing
          : TypingState.inactive,
    );
  }

  Future<void> report(ChatMessage message, String reason) async {
    await session.client.reportEvent(
      mx.RoomId(message.conversationId),
      mx.EventId(message.eventId),
      reason: reason.isEmpty ? null : reason,
    );
  }

  ({String id, String name, bool blocked, bool warn})? destination(
    String? key,
    List<ChatMessage> messages,
  ) {
    final ref = ChatRef.tryParse(key);
    if (ref == null || ref.accountId != accountId) return null;
    final room = session.room(ref.conversationId);
    if (room == null) return null;
    return (
      id: room.id,
      name: session.rooms.displayName(room),
      blocked: session.blocks.contains(room.directChatMatrixID),
      warn:
          !room.encrypted &&
          messages.any(
            (m) =>
                !m.security.plaintext ||
                session.room(m.conversationId)?.encrypted == true,
          ),
    );
  }

  Future<int> forward(
    String id,
    List<ChatMessage> messages,
    AppLocalizations l10n, {
    String? transcript,
  }) => session.messaging(id).forward(messages, l10n, transcript: transcript);
}
