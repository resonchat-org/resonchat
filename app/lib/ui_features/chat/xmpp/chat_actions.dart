// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// View model for the chat page: UI state plus the domain logic that used to
// live in `_ChatPageState`. Everything that needs a `BuildContext` (dialogs,
// notices, navigation, pickers) stays in the page; this class reports
// outcomes and the page decides how to show them.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/chat/forwarding.dart';
import 'package:resonchat/protocols/xmpp/chat/threads.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/encrypted_send.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/occupant_nick.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/rooms.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';
import 'package:resonchat/ui_features/chat/xmpp/room_presentation.dart';

/// What [XmppChatActions.forwardToChat] did.
class ChatForwardResult {
  const ChatForwardResult({
    required this.destPeer,
    this.blocked = false,
    this.outcome,
  });

  final String destPeer;

  /// The destination is blocked; nothing was sent.
  final bool blocked;

  /// Null when blocked or when the view model was disposed before sending.
  final ForwardOutcome? outcome;
  bool get storageFailed => outcome?.refused == ForwardRefusal.storageFailed;
  bool get refusedEncrypted => outcome?.refused == ForwardRefusal.notPlaintext;
}

enum ChatMemberEffectKind {
  left,
  openChat,
  privateMessage,
  destroyFailed,
  syncFailed,
  none,
}

class ChatMemberEffect {
  const ChatMemberEffect(this.kind, {this.jid, this.error});
  final Object? error;

  final ChatMemberEffectKind kind;

  /// Peer JID to open for [ChatMemberEffectKind.openChat].
  final String? jid;
}

/// Profile actions also run from Contacts, where starting a chat view model
/// just to inspect a room would restore archived chats and join rooms.
class XmppRoomActions {
  const XmppRoomActions(this.session);
  final XmppSession session;

  /// Applies the side effects of a [RoomProfilePage] result and says what the
  /// page should do next. Mirrors Conversations startConversation /
  /// privateMessageWith / nextCounterpart.
  Future<ChatMemberEffect> applyMemberResult({
    required String roomJid,
    required bool leaving,
    bool destroyed = false,
    String? jid,
    String? mucPmNick,
  }) async {
    if (destroyed) {
      try {
        return ChatMemberEffect(switch (await session.rooms.destroy(roomJid)) {
          DestroyRoomResult.failed => ChatMemberEffectKind.destroyFailed,
          DestroyRoomResult.syncFailed => ChatMemberEffectKind.syncFailed,
          DestroyRoomResult.destroyed => ChatMemberEffectKind.left,
        });
      } catch (error) {
        return ChatMemberEffect(
          ChatMemberEffectKind.destroyFailed,
          error: error,
        );
      }
    }
    if (leaving) {
      if (!await session.conversations.leaveRoom(roomJid)) {
        return const ChatMemberEffect(ChatMemberEffectKind.syncFailed);
      }
      return const ChatMemberEffect(ChatMemberEffectKind.left);
    }
    // Non-anonymous → bare JID 1:1.
    if (jid != null && jid.isNotEmpty) {
      await session.db.conversationsDao.upsertChat(jid, isGroup: false);
      return ChatMemberEffect(ChatMemberEffectKind.openChat, jid: jid);
    }
    // Stay in room UI, but address the next message privately.
    if (mucPmNick != null && mucPmNick.isNotEmpty) {
      return const ChatMemberEffect(ChatMemberEffectKind.privateMessage);
    }
    return const ChatMemberEffect(ChatMemberEffectKind.none);
  }
}

/// Owns the XMPP subscriptions for one visible conversation.
class XmppChatActions {
  String newThread() => newThreadId();

  String threadForGroupReply(ChatMessage message, List<ChatMessage> messages) =>
      forkNullThreadId(
        isGroup: true,
        targetThreadId: message.threadId,
        targetReplyId: message.eventId,
        messages: messages
            .where((m) => m.privateRecipient == message.privateRecipient)
            .map((m) => (replyTo: m.replyTo, threadId: m.threadId)),
      ) ??
      newThreadId();

  List<ChatMessage> threadMessages(String id, List<ChatMessage> messages) =>
      xmppThreadMessages(id, messages);

  XmppChatActions(
    this.session,
    this.chatKey,
    this.ref,
    this.readState,
    this.update,
  );
  final XmppSession session;
  final String chatKey;
  final Ref ref;
  final ChatUiState Function() readState;
  final void Function(ChatUiState) update;
  bool _disposed = false;
  ChatUiState get state => readState();
  set state(ChatUiState value) {
    if (!_disposed) update(value);
  }

  late final peerJid = ChatRef.tryParse(chatKey)!.conversationId;
  XmppService get _xmpp => session.xmpp;
  AccountDatabase get _db => session.db;
  StreamSubscription<GroupChat?>? _roomSub;
  StreamSubscription<({String nick, bool encryptable})>? _accessSub;
  StreamSubscription<TrackAdvice>? _adviceSub;

  StreamSubscription<JID>? _keyChanges;
  Timer? _warmTimer;
  Set<String> _owners = {};

  void _warmKeys() {
    _warmTimer?.cancel();
    _warmTimer = Timer(const Duration(milliseconds: 200), () async {
      if (_disposed || state.isGroup && !state.mucEncryptable) return;
      try {
        final track = await ref.read(chatTrackProvider(chatKey).future);
        if (_disposed || track == Track.none) return;
        final group = state.isGroup;
        final members = await _xmpp.prepareEncryptedSend(
          peerJid,
          track,
          group: group,
          warmOnly: true,
        );
        if (!_disposed) _owners = {...?members, ?_xmpp.myJid};
      } catch (_) {
        // Offline or still joining. The send itself retries and reports errors.
      }
    });
  }

  void bind() {
    _keyChanges = _xmpp.capabilityChanges.listen((jid) {
      if (_owners.contains(jid.toBare().toString())) _warmKeys();
    });
    _adviceSub = session.inbound.advice.listen(onAdvice);
    unawaited(bootstrapRoom());
  }

  void dispose() {
    _disposed = true;
    _warmTimer?.cancel();
    _keyChanges?.cancel();
    _adviceSub?.cancel();
    _roomSub?.cancel();
    _accessSub?.cancel();
  }
  // --- Room (MODE_MULTI) ----------------------------------------------------

  /// Loads MODE_MULTI state from the chat row (bare room JID + nick).
  Future<void> bootstrapRoom() async {
    // Conversations findOrCreateConversation → restoreFromArchive on open.
    var row = await session.db.conversationsDao.getChat(peerJid);
    if (row != null && row.archived) {
      await session.conversations.restore(peerJid);
      if (_disposed) return;
      row = await session.db.conversationsDao.getChat(peerJid);
    }
    if (_disposed || row == null) return;
    if (!row.isGroup) {
      _warmKeys();
      return;
    }
    _roomSub = _xmpp.membership.occupants(peerJid).listen((chat) {
      if (_disposed || chat == null || state.mucNick.isEmpty) return;
      _warmKeys();
      state = state.copyWith(room: XmppRoomPresentation(chatKey, chat));
      unawaited(refreshCanModerate());
    });
    _accessSub = _db.conversationsDao.watchRoomAccess(peerJid).listen((access) {
      if (_disposed) return;
      final (:nick, :encryptable) = access;
      if (encryptable && nick.isNotEmpty) _warmKeys();
      final opening = !state.isGroup;
      if (!opening) {
        ref.invalidate(chatProvider(chatKey));
        // A policy-only update must not replace the live roster with the
        // offline snapshot or start another round of discovery.
        if (nick == state.mucNick) {
          state = state.copyWith(mucEncryptable: encryptable);
          return;
        }
      }
      final local = nick.isEmpty
          ? null
          : _xmpp.membership.localChat(peerJid, nick: nick);
      state = state.copyWith(
        isGroup: true,
        mucNick: nick,
        mucEncryptable: encryptable,
        canModerate: false,
        room: local == null ? null : XmppRoomPresentation(chatKey, local),
      );
      if (nick.isNotEmpty) {
        // A nick change follows a join, which already discovers the policy
        // for public rooms as well as private ones.
        unawaited(_refreshRoom(nick, discover: opening));
      }
    });
  }

  Object? get rejoinFailure => session.rooms.rejoinFailure(peerJid);

  Future<Object?> joinRoom() async {
    if (state.joiningRoom || !state.needsRoomJoin) return null;
    state = state.copyWith(joiningRoom: true);
    try {
      return await session.rooms.join(peerJid);
    } catch (error) {
      return error;
    } finally {
      if (!_disposed) state = state.copyWith(joiningRoom: false);
    }
  }

  /// Moderator role plus the room advertising XEP-0425.
  Future<void> refreshCanModerate() async {
    if (!state.isGroup) return;
    final jid = peerJid;
    final can = await _xmpp.membership.canModerate(jid);
    if (_disposed || can == state.canModerate) return;
    state = state.copyWith(canModerate: can);
  }

  /// Access and roster changes arrive via their respective subscriptions.
  Future<void> _refreshRoom(String nick, {required bool discover}) async {
    final titleChanged = await session.rooms.refreshMembership(
      peerJid,
      nick,
      discover: discover,
    );
    if (_disposed || state.mucNick != nick) return;
    if (titleChanged) {
      ref.invalidate(chatProvider(chatKey));
      ref.read(chatRowRevisionProvider.notifier).state++;
    }
  }

  SendOptions options(ChatTrackConfirm? confirm) => XmppSendOptions(
    isGroup: state.isGroup,
    mucEncryptable: state.mucEncryptable,
    privateRecipient: state.privateRecipient,
    isDisposed: () => _disposed,
    confirm: confirm,
  );

  // --- Track advice ---------------------------------------------------------

  /// Advice names the conversation it is about; advice about other
  /// conversations is dropped rather than stored.
  void onAdvice(TrackAdvice advice) {
    if (advice.chatJid != peerJid) return;
    if (_disposed) return;
    state = state.copyWith(advice: advice);
  }

  void dismissAdvice() {
    if (state.advice == null) return;
    state = state.copyWith(advice: null);
  }

  void adoptAdvice() {
    final advice = state.advice;
    if (advice == null) return;
    state = state.copyWith(advice: null);
    unawaited(
      ref
          .read(chatTrackOverrideProvider(chatKey).notifier)
          .save(advice.suggestion),
    );
  }

  StanzaForwardItem _stanzaForwardItemFor(ChatMessage message, String body) {
    final isGroup = state.isGroup;
    final author = message.incoming
        ? (isGroup
              ? (occupantNick(message.sender) ?? message.sender)
              : (ref.read(chatProvider(chatKey)).value?.conversationName ??
                    peerJid))
        : session.account.label;
    final ownBare = _xmpp.myJid?.split('/').first;
    final fromFull = isGroup
        ? (message.incoming
              ? (message.sender.contains('/')
                    ? message.sender
                    : '$peerJid/${occupantNick(message.sender) ?? message.sender}')
              : (ownBare == null ? null : '$peerJid/${session.account.label}'))
        : (message.incoming ? message.sender : ownBare);
    final jumpId = isGroup && message.serverId.isNotEmpty
        ? message.serverId
        : null;
    return StanzaForwardItem(
      body: body,
      originChatJid: peerJid,
      author: author,
      messageType: isGroup ? 'groupchat' : 'chat',
      originId: jumpId,
      fromFull: fromFull,
      receivedAt: message.timestamp,
      plaintext: message.security.plaintext,
    );
  }

  // --- Forwarding -----------------------------------------------------------

  /// Multi-select resend: new messages on the destination track (not XEP-0297).
  Future<ChatForwardResult> forwardToChat({
    required List<String> items,
    required AppLocalizations l10n,
    required ChatTrackConfirm confirm,
    required String targetKey,
  }) async {
    final dest = resolveChatKey(targetKey);
    final destPeer = dest.jid;
    if (ref.read(isBlockedProvider(targetKey))) {
      return ChatForwardResult(destPeer: destPeer, blocked: true);
    }
    final epoch = dest.session.xmpp.connectionEpoch;
    final track = await ref.read(chatTrackProvider(targetKey).future);
    final outcome = await runForward(
      items: [
        for (final text in items)
          ForwardItem(body: text, chatJid: peerJid, preformatted: true),
      ],
      track: track,
      send: (text, requested) async {
        if (_disposed || dest.session.xmpp.connectionEpoch != epoch) {
          return SendOutcome(stanzaId: null, track: requested);
        }
        final sent = await dest.session.outbox.forward(
          destPeer,
          ForwardContent.text(text),
          l10n,
          confirm: confirm,
        );
        return SendOutcome(
          stanzaId: sent?.token,
          track: Track.fromStored(sent?.track ?? '') ?? requested,
        );
      },
    );
    return ChatForwardResult(destPeer: destPeer, outcome: outcome);
  }

  /// Long-press: plaintext XEP-0297 `<forwarded/>` on [Track.none].
  Future<ChatForwardResult> forwardStanzaToChat({
    required List<({ChatMessage message, String body})> items,
    required String targetKey,
    String comment = '',
  }) async {
    final dest = resolveChatKey(targetKey);
    final destPeer = dest.jid;
    if (ref.read(isBlockedProvider(targetKey))) {
      return ChatForwardResult(destPeer: destPeer, blocked: true);
    }
    if (_disposed) return ChatForwardResult(destPeer: destPeer);

    final chat = await dest.session.db.conversationsDao.getChat(destPeer);
    final isGroup = chat?.isGroup ?? false;
    final messageType = isGroup ? 'groupchat' : 'chat';
    final outerBody = comment.trim();

    final outcome = await forwardStanzaMessages(
      dest.session.xmpp,
      toJid: JID.fromString(destPeer).toBare(),
      store: (message) => dest.session.messages.storeForward(destPeer, message),
      items: [
        for (final source in items)
          _stanzaForwardItemFor(source.message, source.body),
      ],
      messageType: messageType,
      outerBody: outerBody,
    );
    return ChatForwardResult(destPeer: destPeer, outcome: outcome);
  }
}
