// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// View model for the chat page: UI state plus the domain logic that used to
// live in `_ChatPageState`. Everything that needs a `BuildContext` (dialogs,
// snackbars, navigation, pickers) stays in the page; this class reports
// outcomes and the page decides how to show them.

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/chat/forwarding.dart';
import 'package:resonchat/protocols/xmpp/chat/threads.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/state/xmpp/rooms.dart';
import 'package:resonchat/ui_features/chat/chat_nicks.dart';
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
  const ChatMemberEffect(this.kind, {this.jid});

  final ChatMemberEffectKind kind;

  /// Peer JID to open for [ChatMemberEffectKind.openChat].
  final String? jid;
}

/// Profile actions also run from Contacts, where starting a chat view model
/// just to inspect a room would restore archived chats and join rooms.
class XmppRoomActions {
  const XmppRoomActions(this.session);
  final XmppSession session;

  /// Conversations `destroyRoom`: tear down on the server, then drop local chat.
  ///
  /// Returns false when the IQ failed (room stays).
  Future<bool> destroyRoom(String roomJid) async {
    final ok = await session.xmpp.destroyRoom(roomJid);
    if (!ok) return false;
    final result = await session.db.deleteChat(roomJid);
    await mediaStore.deletePaths(result.paths);
    return true;
  }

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
      final ok = await destroyRoom(roomJid);
      if (!ok) {
        return const ChatMemberEffect(ChatMemberEffectKind.destroyFailed);
      }
      return const ChatMemberEffect(ChatMemberEffectKind.left);
    }
    if (leaving) {
      if (!await session.conversations.leaveRoom(roomJid)) {
        return const ChatMemberEffect(ChatMemberEffectKind.syncFailed);
      }
      return const ChatMemberEffect(ChatMemberEffectKind.left);
    }
    // Non-anonymous → bare JID 1:1.
    if (jid != null && jid.isNotEmpty) {
      await session.db.upsertChat(jid, isGroup: false);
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
        messages: messages.map(
          (m) => (replyTo: m.replyTo, threadId: m.threadId),
        ),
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
    this._failureCtl,
  );
  final XmppSession session;
  final String chatKey;
  final Ref ref;
  final ChatUiState Function() readState;
  final void Function(ChatUiState) update;
  final StreamController<String> _failureCtl;
  bool _disposed = false;
  ChatUiState get state => readState();
  set state(ChatUiState value) {
    if (!_disposed) update(value);
  }

  late final peerJid = ChatRef.tryParse(chatKey)!.conversationId;
  XmppService get _xmpp => session.xmpp;
  AppDatabase get _db => session.db;
  StreamSubscription<DeliveryFailure>? _failureSub;
  StreamSubscription<GroupChat?>? _roomSub;
  StreamSubscription<String>? _nickSub;
  StreamSubscription<TrackAdvice>? _adviceSub;

  void bind() {
    final peer = peerJid;

    _failureSub = session.deliveryFailures.listen((f) {
      if (!_disposed && f.from.toBare().toString() == peer) {
        _failureCtl.add(f.reason);
      }
    });
    _adviceSub = session.inbound.advice.listen(onAdvice);
    unawaited(bootstrapRoom());
  }

  void dispose() {
    _disposed = true;
    _failureSub?.cancel();
    _adviceSub?.cancel();
    _roomSub?.cancel();
    _nickSub?.cancel();
  }
  // --- Room (MODE_MULTI) ----------------------------------------------------

  /// Loads MODE_MULTI state from the chat row (bare room JID + nick).
  Future<void> bootstrapRoom() async {
    // Conversations findOrCreateConversation → restoreFromArchive on open.
    var row = await session.db.getChat(peerJid);
    if (row != null && row.archived) {
      await session.conversations.restore(peerJid);
      if (_disposed) return;
      row = await session.db.getChat(peerJid);
    }
    if (_disposed || row == null || !row.isGroup) return;
    final encryptable = row.mucPrivateNonAnonymous;
    _roomSub = _xmpp.roomOccupants(peerJid).listen((chat) {
      if (_disposed || chat == null || state.mucNick.isEmpty) return;
      state = state.copyWith(room: XmppRoomPresentation(chatKey, chat));
      unawaited(refreshCanModerate());
    });
    _nickSub = _db.watchRoomNick(peerJid).listen((nick) {
      if (_disposed) return;
      final local = nick.isEmpty
          ? null
          : _xmpp.localRoomChat(peerJid, nick: nick);
      state = state.copyWith(
        isGroup: true,
        mucNick: nick,
        mucEncryptable: state.isGroup ? state.mucEncryptable : encryptable,
        canModerate: false,
        room: local == null ? null : XmppRoomPresentation(chatKey, local),
      );
      if (nick.isNotEmpty) unawaited(refreshRoomEncryptable());
    });
  }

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
    final can = await _xmpp.canModerate(jid);
    if (_disposed || can == state.canModerate) return;
    state = state.copyWith(canModerate: can);
  }

  /// Re-query disco so OMEMO availability matches Conversations after join.
  Future<void> refreshRoomEncryptable() async {
    if (!state.isGroup) return;
    final jid = peerJid;
    final info = await session.rooms.refreshMembership(jid);
    if (_disposed || state.needsRoomJoin || info == null) return;
    final encryptable = info.encryptable;
    final titleUpdate = await _roomTitleFromDisco(jid, info.name);
    await _db.upsertChat(
      jid,
      title: titleUpdate,
      isGroup: true,
      mucPrivateNonAnonymous: encryptable,
    );
    if (_disposed) return;
    if (titleUpdate != null) {
      ref.invalidate(chatProvider(chatKey));
      ref.read(chatRowRevisionProvider.notifier).state++;
    }
    if (encryptable != state.mucEncryptable) {
      state = state.copyWith(mucEncryptable: encryptable);
    }
    // Affiliation fetch may have added offline members — reload the list.
    ref.invalidate(roomStateProvider(chatKey));
    final chat = await ref.read(roomStateProvider(chatKey).future);
    if (_disposed || state.needsRoomJoin || chat == null) return;
    state = state.copyWith(room: XmppRoomPresentation(chatKey, chat));

    await refreshCanModerate();
  }

  /// Disco / bookmark name when the stored title is still a JID placeholder.
  Future<String?> _roomTitleFromDisco(String jid, String name) async {
    if (name.isEmpty) return null;
    final row = await _db.getChat(jid);
    final current = row?.title.trim() ?? '';
    final at = jid.indexOf('@');
    final local = at > 0 ? jid.substring(0, at) : jid;
    final placeholder = current.isEmpty || current == jid || current == local;
    if (!placeholder) return null;
    if (current == name) return null;
    return name;
  }

  SendOptions options(ChatTrackConfirm? confirm) => XmppSendOptions(
    isGroup: state.isGroup,
    mucEncryptable: state.mucEncryptable,
    mucPmNick: state.mucPmNick,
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
    unawaited(_setChatTrack(advice.suggestion));
  }

  /// Pins this chat to [track], or clears the override when null.
  /// (`setChatTrack` in providers.dart needs a `WidgetRef`.)
  Future<void> _setChatTrack(Track? track) async {
    await session.db.setTrackOverride(peerJid, track);
    if (_disposed) return;
    ref.invalidate(chatTrackOverrideProvider(chatKey));
    ref.invalidate(chatTrackProvider(chatKey));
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
    required String targetKey,
  }) async {
    final dest = resolveChatKey(targetKey);
    final destPeer = dest.jid;
    if (ref.read(isBlockedProvider(targetKey))) {
      return ChatForwardResult(destPeer: destPeer, blocked: true);
    }
    var track = await ref.read(chatTrackProvider(targetKey).future);
    if (_disposed) return ChatForwardResult(destPeer: destPeer);

    final chat = await dest.session.db.getChat(destPeer);
    final isGroup = chat?.isGroup ?? false;
    final mucEncryptable = chat?.mucPrivateNonAnonymous ?? false;
    if (isGroup && !mucEncryptable) track = Track.none;
    final messageType = isGroup ? 'groupchat' : 'chat';

    final outcome = await forwardMessages(
      dest.session.xmpp,
      toJid: JID.fromString(destPeer).toBare(),
      items: [
        for (final text in items)
          ForwardItem(body: text, chatJid: peerJid, preformatted: true),
      ],
      track: track,
      messageType: messageType,
    );
    if (outcome.ok) {
      final now = DateTime.now();
      for (var i = 0; i < outcome.stanzaId.length; i++) {
        await dest.session.messages.insertMessage(
          MessagesCompanion(
            chatJid: Value(destPeer),
            sender: const Value('me'),
            stanzaId: Value(outcome.stanzaId[i]),
            body: Value(outcome.wireBodies[i]),
            timestamp: Value(now.add(Duration(milliseconds: i))),
            encMode: Value(EncModeToken.forOutgoing(track).wire),
            incoming: const Value(false),
            sendStatus: const Value(MessageSendStatus.send),
          ),
        );
      }
    }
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

    final chat = await dest.session.db.getChat(destPeer);
    final isGroup = chat?.isGroup ?? false;
    final messageType = isGroup ? 'groupchat' : 'chat';
    final outerBody = comment.trim();

    final outcome = await forwardStanzaMessages(
      dest.session.xmpp,
      toJid: JID.fromString(destPeer).toBare(),
      items: [
        for (final source in items)
          _stanzaForwardItemFor(source.message, source.body),
      ],
      messageType: messageType,
      outerBody: outerBody,
    );
    if (outcome.ok) {
      final now = DateTime.now();
      for (var i = 0; i < outcome.stanzaId.length; i++) {
        final persisted = outcome.persisted[i];
        await dest.session.messages.insertMessage(
          MessagesCompanion(
            chatJid: Value(destPeer),
            sender: const Value('me'),
            stanzaId: Value(outcome.stanzaId[i]),
            body: Value(persisted.outerBody),
            forwardFromJid: Value(persisted.forwardFromJid),
            forwardAuthor: Value(persisted.forwardAuthor),
            forwardBody: Value(persisted.forwardBody),
            forwardOriginId: Value(persisted.forwardOriginId),
            forwardStamp: Value(persisted.forwardStamp),
            timestamp: Value(now.add(Duration(milliseconds: i))),
            encMode: Value(EncModeToken.forOutgoing(Track.none).wire),
            incoming: const Value(false),
            sendStatus: const Value(MessageSendStatus.send),
          ),
        );
      }
    }
    return ChatForwardResult(destPeer: destPeer, outcome: outcome);
  }
}
