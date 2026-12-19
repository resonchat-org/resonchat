// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// View model for the chat page: UI state plus the domain logic that used to
// live in `_ChatPageState`. Everything that needs a `BuildContext` (dialogs,
// snackbars, navigation, pickers) stays in the page; this class reports
// outcomes and the page decides how to show them.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/chat/room_presentation.dart';
import 'package:resonchat/ui/chat/upload_progress.dart';
import 'package:resonchat/ui/protocols/matrix/room_presentation.dart';
import 'package:resonchat/ui/protocols/xmpp/chat_actions.dart';

typedef ChatDeleteResult = ({int mine, int deleted});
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

/// One view model per chat ([ChatRef.key]).
///
/// Auto-disposed: its subscriptions (inbound displayed markers, delivery
/// failures, typing, …) mean "this chat is open", so they must not outlive the
/// page that watches it.
final chatViewModelProvider = NotifierProvider.autoDispose
    .family<ChatViewModel, ChatUiState, String>(ChatViewModel.new);

class ChatViewModel extends AutoDisposeFamilyNotifier<ChatUiState, String> {
  bool _disposed = false;

  /// True while we have announced `composing` and not yet `paused`/`active`
  /// (Conversations EditMessage.isUserTyping).
  bool _typingNotified = false;

  /// Clears composing → paused after Config.TYPING_TIMEOUT (8s).
  Timer? _typingTimeout;

  XmppChatActions? extensions;
  final _failureCtl = StreamController<String>.broadcast();
  final _noticeCtl = StreamController<String>.broadcast();

  /// Conversations TYPING_TIMEOUT — seconds of idle before `paused`.
  static const int _typingTimeoutSecs = 8;

  late final _local = localChat(arg);
  String get conversationId => _local.id;
  AppDatabase get _db => _local.db;

  /// Reasons for messages the server refused in *this* conversation, after the
  /// stored row was marked. The page shows the snackbar.
  Stream<String> get failureNotices => _failureCtl.stream;

  /// Plain notices the page should surface (e.g. a MUC join error).
  Stream<String> get notices => _noticeCtl.stream;

  @override
  ChatUiState build(String chatKey) {
    _disposed = false;
    final session = sessionForChat(chatKey);
    var initial = const ChatUiState();
    if (session is MatrixSession) {
      ChatUiState project(ChatUiState current) {
        final room = session.room(conversationId);
        if (room == null) return current;
        return current.copyWith(
          isGroup: !room.isDirectChat,
          room: MatrixRoomPresentation(room),
          mucNick: session.account.userId,
          peerTyping:
              room.typingUsers.any((user) => user.id != session.account.userId)
              ? TypingState.composing
              : TypingState.inactive,
        );
      }

      initial = project(initial);
      final updates = session.roomChanges.listen((_) {
        _set(project);
      });
      ref.onDispose(updates.cancel);
      unawaited(session.conversations.restore(conversationId));
    }
    if (session is XmppSession) {
      extensions = XmppChatActions(
        session,
        arg,
        ref,
        () => state,
        (value) => state = value,
        _failureCtl,
        _noticeCtl,
      )..bind();
    }
    ref.onDispose(() {
      _disposed = true;
      _typingTimeout?.cancel();
      extensions?.dispose();
      _failureCtl.close();
      _noticeCtl.close();
    });

    return initial;
  }

  void _set(ChatUiState Function(ChatUiState s) f) {
    if (_disposed) return;
    state = f(state);
  }

  Future<String?> loadDraft() => _db.draft(conversationId);

  /// Sets or clears the in-room private-message counterpart.
  void setMucPmNick(String? nick) => _set((s) => s.copyWith(mucPmNick: nick));

  // --- Read markers / chat states ------------------------------------------

  MessagingService _messaging([ChatTrackConfirm? confirm]) =>
      messagingFor(arg, options: extensions?.options(confirm));
  Future<void> sendDisplayedForLatest() =>
      _messaging().sendDisplayedForLatest();

  /// Marks the chat read locally and sends XEP-0333 `<displayed/>`
  /// (Conversations `markRead` → `DisplayedManager.displayed`).
  ///
  /// Called when the newest row becomes visible and again as the page goes
  /// away. Safe in both places: everything that needs `ref` is read before the
  /// first await.
  Future<void> markReadAndSendDisplayed() async {
    final messaging = _messaging();

    // Capture before any await: dispose fires this without awaiting, and a
    // message can arrive before markChatRead runs. The marker must be "left
    // at", not "SQL finished at", or that message is wiped from the badges.
    final leftAt = DateTime.now();
    await messaging.markRead(leftAt);

    await messaging.sendDisplayedForLatest();
  }

  /// Publishes leave chat state (Conversations `updateChatState`): paused if a
  /// draft remains, else active.
  Future<void> publishComposerChatState({required bool composerEmpty}) async {
    _typingTimeout?.cancel();
    _typingNotified = false;
    await _messaging().type(
      composerEmpty ? TypingState.inactive : TypingState.paused,
    );
  }

  /// Draft saved on every keystroke (the app can be killed or the chat
  /// switched from a notification, neither of which gives a callback), then
  /// the XEP-0085 part.
  void onInputChanged(String value) {
    unawaited(_db.setDraft(conversationId, value));
    _notifyTypingOnInput(value);
  }

  /// XEP-0085 send path aligned with Conversations EditMessage:
  /// composing on first non-empty keystroke, paused after idle timeout,
  /// active when the box is cleared.
  void _notifyTypingOnInput(String value) {
    // Groupchat chat-states are not the 1:1 typing model.
    if (state.isGroup) return;

    _typingTimeout?.cancel();
    final length = value.trim().length;
    final messaging = _messaging();

    if (length == 0) {
      // onTextDeleted → DEFAULT_CHAT_STATE (active).
      _typingNotified = false;
      unawaited(messaging.type(TypingState.inactive));
      return;
    }

    _typingTimeout = Timer(const Duration(seconds: _typingTimeoutSecs), () {
      if (!_typingNotified) return;
      // onTypingStopped → paused; next keystroke re-sends composing.
      _typingNotified = false;
      unawaited(messaging.type(TypingState.paused));
    });

    if (!_typingNotified) {
      _typingNotified = true;
      unawaited(messaging.type(TypingState.composing));
    }
  }

  /// The page put a stored draft back into the composer.
  void onDraftRestored(String draft) {
    _typingNotified = draft.trim().isNotEmpty;
  }

  /// The composer was emptied by a successful send: drop the draft and tell
  /// the peer we are no longer composing.
  void onMessageSent() {
    _typingTimeout?.cancel();
    unawaited(_db.setDraft(conversationId, null));
    _typingNotified = false;
    if (!state.isGroup) {
      unawaited(_messaging().type(TypingState.inactive));
    }
  }

  // --- Sending --------------------------------------------------------------

  /// Sends [text] on the conversation's track, asking via [confirm] when it
  /// cannot be used. The page owns the composer: it clears the input when
  /// [ChatSendResult.queued] is true (row already in the local DB).
  Future<ChatSendResult> sendText(
    String text, {
    required ChatTrackConfirm confirm,
    required AppLocalizations l10n,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  }) async {
    if (state.sending) return const ChatSendResult();
    _set((s) => s.copyWith(sending: true));
    try {
      final MessagingService messaging = _messaging(confirm);
      return await messaging.sendText(
        text,
        l10n: l10n,
        reply: reply,
        onQueued: () => _set((s) => s.copyWith(sending: false)),
        threadId: threadId,
        threadParent: threadParent,
      );
    } finally {
      _set((s) => s.copyWith(sending: false));
    }
  }

  /// Fails any outgoing row still `waiting` from a previous run.
  ///
  /// Rows are inserted before the track/socket work, so a crash or a send
  /// path that threw outside its own handler leaves one on the clock with
  /// nothing left to advance it. Anything older than [staleAfter] cannot
  /// belong to an in-flight send in this process.
  Future<int> reconcileStaleWaiting({
    required String reason,
    Duration staleAfter = const Duration(minutes: 2),
  }) => _db.failStaleOutgoingWaiting(
    conversationId,
    before: DateTime.now().subtract(staleAfter),
    reason: reason,
  );

  /// Whether the server offers XEP-0363 upload.
  Future<bool> isUploadAvailable() => _messaging().isUploadAvailable();

  /// Shows / hides the page's picker barrier.
  void setPickingFile(bool picking) =>
      _set((s) => s.copyWith(pickingFile: picking));

  Future<ChatAttachResult> sendAttachmentBytes(
    List<int> bytes, {
    required String fileName,
    required ChatTrackConfirm confirm,
    required AppLocalizations l10n,
    String? mimeOverride,
  }) async {
    if (state.sending) return const ChatAttachResult();
    _set((s) => s.copyWith(sending: true));
    final key = arg;
    try {
      return await _messaging(confirm).sendAttachmentBytes(
        bytes,
        fileName: fileName,
        l10n: l10n,
        mimeOverride: mimeOverride,
        progress: (id, sent, total) {
          if (_disposed) return;
          ref.read(fileUploadProgressProvider((key, id)).notifier).state =
              total == 0 ? null : FileUploadProgress(sent: sent, total: total);
        },
      );
    } finally {
      _set((s) => s.copyWith(sending: false));
    }
  }

  Stream<List<SavedSticker>> watchStickers() => _db.watchStickers().map(
    (rows) => [for (final row in rows) (id: row.id, image: row.image)],
  );

  /// Saves image bytes with every send-link left empty.
  ///
  /// A hash that is already stored returns that row instead of inserting.
  Future<StickerSave> saveStickerImage(Uint8List image, String mime) =>
      _db.addSticker(image: image, mime: mime);

  Future<void> deleteSticker(int id) => _db.deleteSticker(id);

  Future<ChatAttachResult> sendSticker(
    SavedSticker sticker, {
    required ChatTrackConfirm confirm,
    required AppLocalizations l10n,
  }) async {
    if (state.sending) return const ChatAttachResult();
    _set((s) => s.copyWith(sending: true));
    try {
      return await _messaging(confirm).sendSticker(sticker, l10n: l10n);
    } finally {
      _set((s) => s.copyWith(sending: false));
    }
  }

  // --- Reactions / retraction / correction ----------------------------------

  Future<bool> toggleReaction(String targetId, String emoji) =>
      _messaging().toggleReaction(targetId, emoji);

  Future<bool> retractMessage(String targetId) =>
      _messaging().retractMessage(targetId);

  Future<String?> submitCorrection(
    String targetId,
    String body, {
    required AppLocalizations l10n,
  }) => _messaging().submitCorrection(targetId, body, l10n: l10n);

  Future<ChatDeleteResult> deleteMineByIds(List<String> ids) async {
    final messaging = _messaging();
    final rows = await ref.read(messagesProvider(arg).future);
    final mine = rows
        .where((m) => !m.incoming && ids.contains(m.eventId))
        .toList();
    var deleted = 0;
    for (final m in mine) {
      if (state.isGroup && m.serverId.isEmpty) continue;
      if (!await messaging.retractMessage(m.eventId)) break;
      deleted++;
    }
    return (mine: mine.length, deleted: deleted);
  }
  // --- Misc reads -----------------------------------------------------------

  /// Whether the message with [stanzaId] is pinned in this chat.
  Future<bool> isPinned(String stanzaId) =>
      _db.isPinned(conversationId, stanzaId);

  /// Pins or unpins a message.
  Future<void> togglePinned(String stanzaId) =>
      _db.togglePinned(conversationId, stanzaId);

  /// Bodies of the pinned messages in [ids], keyed by stanza id.
  Future<Map<String, ({String body, String sender, DateTime at})>> pinnedBodies(
    List<String> ids,
  ) async {
    final messages = await ref.read(messagesProvider(arg).future);
    return {
      for (final m in messages)
        if (ids.contains(m.eventId))
          m.eventId: (body: m.body, sender: m.sender, at: m.timestamp),
    };
  }

  late final Timeline timeline = timelineFor(arg);
}
