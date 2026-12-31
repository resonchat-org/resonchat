// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';
import 'package:resonchat/ui_core/navigation/shared_draft.dart';
import 'package:resonchat/ui_features/chat/room_presentation.dart';

const Object _keep = Object();

/// Only the page which began consuming this exact hand-off may finish it.
/// If navigation covered it during draft restoration, release the XMPP slot
/// without taking over a later request for the same conversation.
SharedDraft? takeComposerPrefill(SharedDraft pending, {required bool current}) {
  if (!identical(sharedDraft.value, pending)) return null;
  if (current || pending.source.requiresEmptyComposer) sharedDraft.value = null;
  return current ? pending : null;
}

class ChatUiState {
  const ChatUiState({
    this.isGroup = false,
    this.joiningRoom = false,
    this.mucNick = '',
    this.mucEncryptable = false,
    this.canModerate = false,
    this.room,
    this.privateRecipient,
    this.advice,
    this.sending = false,
    this.pickingFile = false,
  });

  /// Conversations MODE_MULTI — from the chat row, never from parsing the JID.
  final bool isGroup;
  final String mucNick;
  final bool joiningRoom;
  bool get needsRoomJoin => isGroup && mucNick.isEmpty;

  /// Conversations `isPrivateAndNonAnonymous` — OMEMO allowed only then.
  final bool mucEncryptable;

  /// Moderator in a room that advertises XEP-0425.
  final bool canModerate;

  /// The group chat being shown, or null for 1:1 / not loaded yet.
  final RoomPresentation? room;

  /// Conversations `nextCounterpart` nick for in-room private messages.
  final RoomRecipient? privateRecipient;
  String? get mucPmNick => privateRecipient?.nick;

  /// An external prefill must never reset a private destination. XMPP links
  /// additionally require a fresh composer rather than combining two intents.
  bool acceptsXmppPrefill({
    required bool requiresEmptyComposer,
    required bool hasText,
    required bool replying,
    required bool editing,
    required bool threaded,
    required bool selecting,
  }) =>
      privateRecipient == null &&
      !sending &&
      !pickingFile &&
      !replying &&
      !editing &&
      !threaded &&
      !selecting &&
      (!requiresEmptyComposer || !hasText);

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
    bool? joiningRoom,
    String? mucNick,
    bool? mucEncryptable,
    bool? canModerate,
    Object? room = _keep,
    Object? privateRecipient = _keep,
    Object? advice = _keep,
    bool? sending,
    bool? pickingFile,
  }) {
    return ChatUiState(
      isGroup: isGroup ?? this.isGroup,
      joiningRoom: joiningRoom ?? this.joiningRoom,
      mucNick: mucNick ?? this.mucNick,
      mucEncryptable: mucEncryptable ?? this.mucEncryptable,
      canModerate: canModerate ?? this.canModerate,
      room: identical(room, _keep) ? this.room : room as RoomPresentation?,
      privateRecipient: identical(privateRecipient, _keep)
          ? this.privateRecipient
          : privateRecipient as RoomRecipient?,
      advice: identical(advice, _keep) ? this.advice : advice as TrackAdvice?,
      sending: sending ?? this.sending,
      pickingFile: pickingFile ?? this.pickingFile,
    );
  }
}
