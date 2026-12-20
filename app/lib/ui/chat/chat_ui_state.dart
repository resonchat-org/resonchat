// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';
import 'package:resonchat/ui/chat/room_presentation.dart';

const Object _keep = Object();

class ChatUiState {
  const ChatUiState({
    this.isGroup = false,
    this.mucNick = '',
    this.mucEncryptable = false,
    this.canModerate = false,
    this.room,
    this.mucPmNick,
    this.peerTyping = TypingState.inactive,
    this.advice,
    this.sending = false,
    this.pickingFile = false,
  });

  /// Conversations MODE_MULTI — from the chat row, never from parsing the JID.
  final bool isGroup;
  final String mucNick;

  /// Conversations `isPrivateAndNonAnonymous` — OMEMO allowed only then.
  final bool mucEncryptable;

  /// Moderator in a room that advertises XEP-0425.
  final bool canModerate;

  /// The group chat being shown, or null for 1:1 / not loaded yet.
  final RoomPresentation? room;

  /// Conversations `nextCounterpart` nick for in-room private messages.
  final String? mucPmNick;

  /// Peer chat state (Conversations ChatStateManager.incoming).
  final TypingState peerTyping;

  /// Most recent advice about *this* conversation, or null.
  final TrackAdvice? advice;

  /// Guards against a double tap sending twice while the first send awaits.
  final bool sending;

  /// True while the system file picker is open — freezes the chat behind it.
  final bool pickingFile;

  /// Nullable fields are replaced
  /// by whatever is passed, including an explicit `null`; omit to keep.
  ChatUiState copyWith({
    bool? isGroup,
    String? mucNick,
    bool? mucEncryptable,
    bool? canModerate,
    Object? room = _keep,
    Object? mucPmNick = _keep,
    TypingState? peerTyping,
    Object? advice = _keep,
    bool? sending,
    bool? pickingFile,
  }) {
    return ChatUiState(
      isGroup: isGroup ?? this.isGroup,
      mucNick: mucNick ?? this.mucNick,
      mucEncryptable: mucEncryptable ?? this.mucEncryptable,
      canModerate: canModerate ?? this.canModerate,
      room: identical(room, _keep) ? this.room : room as RoomPresentation?,
      mucPmNick: identical(mucPmNick, _keep)
          ? this.mucPmNick
          : mucPmNick as String?,
      peerTyping: peerTyping ?? this.peerTyping,
      advice: identical(advice, _keep) ? this.advice : advice as TrackAdvice?,
      sending: sending ?? this.sending,
      pickingFile: pickingFile ?? this.pickingFile,
    );
  }
}
