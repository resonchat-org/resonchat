// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// View model for the chat page: UI state plus the domain logic that used to
// live in `_ChatPageState`. Everything that needs a `BuildContext` (dialogs,
// notices, navigation, pickers) stays in the page; this class reports
// outcomes and the page decides how to show them.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show EventStatus;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/persistence/sticker_library.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_image.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_service.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';
import 'package:resonchat/ui_features/chat/matrix/chat_actions.dart';
import 'package:resonchat/ui_features/chat/media/upload_progress.dart';
import 'package:resonchat/ui_features/chat/xmpp/chat_actions.dart';

enum StickerChoice { crop, image, skip }

typedef ReviewSticker =
    Future<({StickerChoice choice, Uint8List? crop})?> Function(
      Uint8List bytes, {
      required bool canCrop,
      required bool publishing,
    });

typedef ChatDeleteResult = ({int mine, int deleted});

/// One view model per chat ([ChatRef.key]).
///
/// Typing and room subscriptions live only while the page watches this model.
final chatViewModelProvider = NotifierProvider.autoDispose
    .family<ChatViewModel, ChatUiState, String>(ChatViewModel.new);

/// Coordinates chat actions and subscriptions for one conversation.
class ChatViewModel extends Notifier<ChatUiState> {
  ChatViewModel(this.chatKey);
  final String chatKey;

  late final _typing = ComposerTyping((state) async {
    if (!_sessionActive) return;
    try {
      await _messaging().type(state);
    } catch (_) {
      // A transient typing notification should never interrupt a send.
    }
  }, () => _sessionActive ? _messaging().typingRefresh : null);

  XmppChatActions? xmpp;
  MatrixChatActions? matrix;

  late final _owner = sessionForChat(chatKey);
  bool get _sessionActive =>
      identical(accountHub.session(_owner.account.id), _owner);
  late final _local = localChat(chatKey);
  String get conversationId => _local.id;
  AppDatabase get _db => _local.db;
  Outbox get outbox => _owner.outbox;
  bool get _offline => !outbox.online;
  Future<bool> _shouldQueue() => _offline
      ? Future.value(true)
      : _db.metaValue(Outbox.key(conversationId)).then((v) => v != null);

  @override
  ChatUiState build() {
    final session = _owner;
    var initial = const ChatUiState();

    if (session is MatrixSession) {
      final actions = matrix = MatrixChatActions(session, conversationId);
      initial = actions.project(initial);
      final updates = session.roomChanges.listen((_) {
        _set(actions.project);
      });
      ref.onDispose(updates.cancel);
      unawaited(session.conversations.restore(conversationId));
    }
    if (session is XmppSession) {
      xmpp = XmppChatActions(
        session,
        chatKey,
        ref,
        () => state,
        (value) => state = value,
      )..bind();
    }
    ref.onDispose(() {
      _typing.cancel();
      xmpp?.dispose();
    });

    return initial;
  }

  void _set(ChatUiState Function(ChatUiState s) f) {
    if (!ref.mounted) return;
    state = f(state);
  }

  /// Retries an outgoing failure in the current chat while online.
  ///
  /// Returns false for a stale selection or an ineligible message.
  Future<bool> retry(
    ChatMessage m,
    ChatTrackConfirm confirm,
    AppLocalizations l, {
    String? edited,
  }) async {
    if (m.incoming ||
        m.sendStatus != MessageSendStatus.sendFailed ||
        m.conversationId != conversationId ||
        _offline) {
      return false;
    }
    if (matrixTimeline case final matrix?) {
      return matrix.retry(m, edited: edited);
    }
    return (_messaging(confirm) as XmppMessaging).retry(m, l, edited: edited);
  }

  /// Discards a failed outgoing message only if it belongs to this
  /// conversation.
  Future<void> discardFailed(ChatMessage m) async {
    if (m.incoming ||
        m.sendStatus != MessageSendStatus.sendFailed ||
        m.conversationId != conversationId) {
      return;
    }
    if (matrixTimeline case final matrix?) {
      final e = await matrix.localEvent(m);
      if (e != null && e.status == EventStatus.error) await e.cancelSend();
      return;
    }
    final result = await _db.discardFailed(int.parse(m.id), conversationId);
    await mediaStore.deletePaths(result.paths);
  }

  Future<({String text, RoomRecipient? recipient})?> loadDraft() async {
    if (xmpp == null) {
      final text = await _db.draft(conversationId);
      return text == null ? null : (text: text, recipient: null);
    }
    final draft = await _db.xmppDraft(conversationId);
    if (draft == null) return null;
    final route = draft.route;
    final recipient = route == null
        ? null
        : decodeRecipient(conversationId, route);
    if (route != null && recipient == null) {
      throw const FormatException('Invalid private recipient');
    }
    return (text: draft.text, recipient: recipient);
  }

  /// Sets or clears the in-room private-message counterpart.
  void setPrivateRecipient(RoomRecipient? recipient) =>
      _set((s) => s.copyWith(privateRecipient: recipient));

  // --- Read markers / chat states ------------------------------------------

  MessagingService _messaging([ChatTrackConfirm? confirm]) =>
      messagingFor(chatKey, options: xmpp?.options(confirm));
  Future<void> markRead(ChatMessage through) async {
    if (xmpp != null && !_sessionActive) return;
    await _messaging().markRead(through);
  }

  Future<void> publishComposerChatState({required bool composerEmpty}) =>
      _typing.stop(paused: !composerEmpty);

  /// Saves the draft and updates typing notifications as the composer changes.
  void onInputChanged(String value) {
    if (!_sessionActive) return;
    unawaited(
      xmpp == null
          ? _db.setDraft(conversationId, value)
          : _db.setXmppDraft(
              conversationId,
              value,
              route: state.privateRecipient?.encode(),
            ),
    );
    if (value.trim().isEmpty) {
      unawaited(publishComposerChatState(composerEmpty: true));
      return;
    }
    _typing.input();
  }

  // --- Sending --------------------------------------------------------------

  /// Sends [text] on the conversation's track, asking via [confirm] when it
  /// cannot be used. Transfer the draft before any local echo can appear.
  /// A retained bubble owns the message even when delivery fails.
  Future<ChatSendResult> sendText(
    String text, {
    required String? draft,
    required ChatTrackConfirm confirm,
    required AppLocalizations l10n,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  }) async {
    if (state.sending || state.needsRoomJoin) return const ChatSendResult();
    _set((s) => s.copyWith(sending: true));
    final db = _db;
    final id = conversationId;
    if (draft != null) unawaited(publishComposerChatState(composerEmpty: true));
    final finishHandoff = draft == null ? null : db.beginDraftHandoff(id);
    var released = false;
    void releaseComposer() {
      if (released) return;
      released = true;
      finishHandoff?.call();
      _set((s) => s.copyWith(sending: false));
    }

    var retained = false;
    final recipient = state.privateRecipient;
    try {
      final messaging = _messaging(confirm);
      if (await _shouldQueue()) {
        await outbox.enqueue(
          conversationId,
          text,
          l10n,
          thread: threadId,
          parent: threadParent,
          reply: reply,
          pm: recipient,
          submittedDraft: draft,
        );
        retained = true;
        return const ChatSendResult(queued: true);
      }
      if (!ref.mounted) return const ChatSendResult();
      final result = await messaging.sendText(
        text,
        l10n: l10n,
        reply: reply,
        onQueued: releaseComposer,
        submittedDraft: draft,
        threadId: threadId,
        threadParent: threadParent,
      );
      retained = result.queued || result.sent;
      return result;
    } on RoomSendFailure catch (failure) {
      return ChatSendResult(failureReason: failure.label(l10n));
    } catch (_) {
      retained = released;
      return ChatSendResult(
        queued: retained,
        failureReason: l10n.notConnectedTryAgain,
      );
    } finally {
      try {
        // After onQueued, only the adapter may remove its local echo and
        // restore the corresponding draft in the same transaction.
        if (!released && !retained && draft != null) {
          await db.restoreUnsentDraft(id, draft, route: recipient?.encode());
        }
      } finally {
        releaseComposer();
      }
    }
  }

  /// Whether the server offers XEP-0363 upload.
  Future<bool> isUploadAvailable() async =>
      _offline || await _messaging().isUploadAvailable();

  /// Shows / hides the page's picker barrier.
  void setPickingFile(bool picking) =>
      _set((s) => s.copyWith(pickingFile: picking));

  MatrixTimeline? get matrixTimeline =>
      timeline is MatrixTimeline ? timeline as MatrixTimeline : null;
  bool get isMatrix => matrixTimeline != null;

  /// Sends [bytes] or stores them in the account outbox for a deferred
  /// transfer.
  Future<ChatAttachResult> sendAttachmentBytes(
    List<int> bytes, {
    String threadId = '',
    String threadParent = '',
    required String fileName,
    required ChatTrackConfirm confirm,
    required AppLocalizations l10n,
    String? mimeOverride,
  }) async {
    if (state.sending || state.needsRoomJoin) return const ChatAttachResult();
    _set((s) => s.copyWith(sending: true));
    final key = chatKey;
    try {
      final recipient = state.privateRecipient;
      final messaging = _messaging(confirm);
      if (await _shouldQueue()) {
        await outbox.enqueue(
          conversationId,
          fileName,
          l10n,
          thread: threadId,
          parent: threadParent,
          bytes: bytes,
          mime: mimeOverride,
          pm: recipient,
        );
        return const ChatAttachResult(queued: true);
      }
      if (!ref.mounted) return const ChatAttachResult();
      return await messaging.sendAttachmentBytes(
        bytes,
        fileName: fileName,
        l10n: l10n,
        threadId: threadId,
        threadParent: threadParent,
        mimeOverride: mimeOverride,
        progress: (id, sent, total) {
          if (!ref.mounted) return;
          ref.read(fileUploadProgressProvider((key, id)).notifier).state =
              total == 0 ? null : FileUploadProgress(sent: sent, total: total);
        },
      );
    } on RoomSendFailure catch (failure) {
      return ChatAttachResult(failureReason: failure.label(l10n));
    } catch (_) {
      return ChatAttachResult(failureReason: l10n.notConnectedTryAgain);
    } finally {
      _set((s) => s.copyWith(sending: false));
    }
  }

  late final stickerLibrary = StickerLibrary(_db);

  Future<ChatAttachResult> sendSticker({
    required StickerSource source,
    required bool asImage,
    required ReviewSticker review,
    String threadId = '',
    String threadParent = '',
    required ChatTrackConfirm confirm,
    required AppLocalizations l10n,
  }) async {
    if (state.sending || state.needsRoomJoin) return const ChatAttachResult();
    _set((s) => s.copyWith(sending: true));
    var released = false;
    void releaseComposer() {
      if (released) return;
      released = true;
      _set((s) => s.copyWith(sending: false));
    }

    try {
      final recipient = state.privateRecipient;
      final messaging = _messaging(confirm);
      OutgoingSticker selection;
      switch (source) {
        case AlbumSticker():
          selection = source.outgoing(asImage: asImage);
        case PackSticker(:final record):
          final bytes = await stickerPackItemBytes(record.pack.items.single);
          if (!ref.mounted) return const ChatAttachResult();
          if (bytes == null || bytes.isEmpty) {
            return ChatAttachResult(failureReason: l10n.stickerCannotSend);
          }
          selection = OutgoingSticker(bytes, asImage: asImage, pack: record);
      }
      final bytes = selection.bytes;
      if (!asImage && !isMatrix) {
        final info = inspectStickerImage(bytes);
        if (info == null || !info.ready) {
          final result = await review(
            bytes,
            canCrop: info != null,
            publishing: false,
          );
          if (result == null || !ref.mounted) return const ChatAttachResult();
          if (result.choice == StickerChoice.image) {
            selection = selection.asImageAttachment();
          } else {
            final copy = await stickerLibrary.saveCrop(
              result.crop!,
              source is AlbumSticker ? source.albumId : defaultStickerAlbumId,
            );
            selection = OutgoingSticker(
              result.crop!,
              asImage: false,
              resourceId: copy.resourceId,
            );
          }
        }
      }
      if (!ref.mounted) return const ChatAttachResult();
      if (await _shouldQueue()) {
        await outbox.enqueue(
          conversationId,
          selection.asImage ? l10n.sendAsImage : l10n.sendAsSticker,
          l10n,
          thread: threadId,
          parent: threadParent,
          sticker: selection,
          pm: recipient,
        );
        releaseComposer();
        return const ChatAttachResult(queued: true);
      }
      if (!ref.mounted) return const ChatAttachResult();
      return await messaging.sendSticker(
        selection,
        threadId: threadId,
        threadParent: threadParent,
        l10n: l10n,
        onQueued: releaseComposer,
      );
    } on RoomSendFailure catch (failure) {
      return ChatAttachResult(failureReason: failure.label(l10n));
    } catch (_) {
      return ChatAttachResult(failureReason: l10n.notConnectedTryAgain);
    } finally {
      releaseComposer();
    }
  }

  // --- XEP-0449 sticker packs ---------------------------------------------

  /// Installed sticker packs for this account, in display order.
  Stream<List<StickerPackRecord>> watchStickerPacks() {
    final session = sessionForChat(chatKey);
    if (session is XmppSession) return session.stickerPacks.watchRecords();
    return const Stream.empty();
  }

  /// Verified bytes for one pack item, fetching/caching on first use.
  Future<Uint8List?> stickerPackItemBytes(StickerItem item) async {
    final session = sessionForChat(chatKey);
    if (session is! XmppSession) return null;
    return session.stickerPacks.bytesForItem(item);
  }

  Future<StickerPackImportResult> importStickerPack(String uri) async {
    final session = sessionForChat(chatKey);
    if (session is! XmppSession) {
      return const StickerPackImportResult(
        failure: StickerPackFailure.unsupported,
      );
    }
    return session.stickerPacks.importFromUri(uri);
  }

  Future<StickerPackPublishResult?> publishStickerAlbum({
    required int albumId,
    required Set<int> resourceIds,
    required ReviewSticker review,
    required String name,
    String summary = '',
  }) async {
    final session = sessionForChat(chatKey);
    if (session is! XmppSession) {
      return const StickerPackPublishResult(
        failure: StickerPackFailure.unsupported,
      );
    }
    // Finish all decisions before uploading anything. Keep this snapshot
    // fixed even when saving a crop adds a new item to the album.
    final ids = <int>{};
    for (final row in await _db.confirmedAlbumStickers(albumId, resourceIds)) {
      if (!ref.mounted) return null;
      final info = inspectStickerImage(row.image);
      if (info != null && info.ready) {
        ids.add(row.id);
        continue;
      }
      final result = await review(
        row.image,
        canCrop: info != null,
        publishing: true,
      );
      if (result == null || !ref.mounted) return null;
      if (result.choice == StickerChoice.skip) continue;
      final saved = await stickerLibrary.saveCrop(result.crop!, albumId);
      ids.add(saved.resourceId);
    }
    if (!ref.mounted) return null;
    return session.stickerPacks.publishStickerAlbum(
      albumId: albumId,
      resourceIds: ids,
      name: name,
      summary: summary,
    );
  }

  Future<void> removeStickerPack(StickerPackRecord record) async {
    final session = sessionForChat(chatKey);
    if (session is! XmppSession) return;
    await session.stickerPacks.removeRecord(record);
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
    required ChatTrackConfirm confirm,
  }) => _messaging(confirm).submitCorrection(targetId, body, l10n: l10n);

  Future<ChatDeleteResult> deleteMineByIds(List<String> ids) async {
    final messaging = _messaging();
    final rows = await ref.read(messagesProvider(chatKey).future);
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

  /// Whether [message]'s pin key resolves unambiguously to its stored row.
  ///
  /// The pin table is keyed by the event id. Two rows can share one id (a
  /// peer reusing an id, different room occupants, or an incoming/outgoing
  /// collision), and the local pin model cannot tell them apart without a
  /// message-identity change. Those rows are not offered as pin targets.
  Future<bool> isPinTargetUnique(ChatMessage message) async {
    if (message.eventId.isEmpty || message.retracted) return false;
    final row = await _db.messageWithStanzaId(conversationId, message.eventId);
    return row != null && row.id.toString() == message.id;
  }

  /// Idempotently pins ([pinned] true) or unpins [message], revalidating its
  /// exact local row inside the database transaction. Returns true only when
  /// the stored pin state changed.
  Future<bool> setPinnedMessage(ChatMessage message, bool pinned) {
    final rowId = int.tryParse(message.id);
    if (rowId == null || message.eventId.isEmpty || message.retracted) {
      return Future.value(false);
    }
    return _db.setMessagePinned(
      chatJid: conversationId,
      rowId: rowId,
      stanzaId: message.eventId,
      pinned: pinned,
    );
  }

  Future<void> unpin(String id) => _db.unpin(conversationId, id);

  late final Timeline timeline = timelineFor(chatKey);
}
