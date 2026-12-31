// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/domain/messaging/batch_pacer.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_link.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_database.dart';
import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/translate/outgoing_text.dart';
import 'package:resonchat/translate/translation_service.dart';

abstract interface class MatrixConversation implements MessagingService {
  Future<int> forward(
    List<ChatMessage> messages,
    AppLocalizations l10n, {
    String? transcript,
  });
}

/// Sends room events and associates local transactions with their server
/// echoes.
class MatrixMessaging implements MatrixConversation, OutgoingTransport {
  MatrixMessaging(
    this.session,
    this.id, {
    this.transactionId,
    this.kind = DeliveryKind.message,
    this.expected,
  });
  final DeliveryKind kind;
  final OutgoingJob? expected;
  final String? transactionId;

  @override
  Future<bool> retry(
    ChatMessage m,
    AppLocalizations l, {
    String? edited,
  }) async {
    if (m.conversationId != id || m.incoming) return false;
    final event = await session.timeline(id).localEvent(m);
    if (event == null ||
        !event.status.isError ||
        session.blocks.contains(room.directChatMatrixID)) {
      return false;
    }
    try {
      await prepareMatrixSend(room);
    } on MatrixNoEligibleDevice {
      return false;
    } on StateError {
      return false;
    }
    final token = event.transactionId ?? event.eventId;
    if (edited == null) {
      return await _database.submit(
            id,
            token,
            () => event.sendAgain(txid: token),
          ) !=
          null;
    }
    return await room.sendEvent(
          {...event.content, 'body': edited}
            ..remove('formatted_body')
            ..remove('format'),
          txid: event.transactionId ?? event.eventId,
        ) !=
        null;
  }

  /// Checks whether this account already owns an event for the queued [token].
  Future<bool> hasLocalEcho(String? token) async {
    if (token == null) return false;
    final event = await session.client.database.getEventById(
      mx.EventId(token),
      room,
    );
    return event != null && event.senderId == session.client.userID;
  }

  MatrixDatabase get _database => session.client.database as MatrixDatabase;

  final MatrixSession session;
  final String id;
  mx.Room get room => session.rooms.room(id);

  @override
  Duration get typingRefresh => const Duration(seconds: 20);

  @override
  Future<void> type(TypingState state) async {
    if (session.closed ||
        !session.sendTypingNotifications ||
        session.blocks.contains(session.room(id)?.directChatMatrixID)) {
      return;
    }
    try {
      await room.setTyping(state == TypingState.composing, timeout: 30000);
    } catch (_) {}
  }

  String? _readMarker;
  @override
  Future<void> markRead(ChatMessage through) async {
    if (session.closed ||
        through.serverId.isEmpty ||
        _readMarker == through.serverId) {
      return;
    }
    final current = session.room(id);
    if (current == null ||
        session.blocks.contains(current.directChatMatrixID)) {
      return;
    }
    final marker = mx.EventId(through.serverId);
    _readMarker = marker;
    try {
      // The SDK still sends m.read.private when public receipts are disabled.
      await current.setReadMarker(marker, mRead: marker);
    } catch (_) {
      if (_readMarker == marker) _readMarker = null;
      rethrow;
    }
  }

  @override
  Future<bool> isUploadAvailable() async => session.client.isLogged();

  @override
  Future<ChatSendResult> sendText(
    String text, {
    required AppLocalizations l10n,
    required void Function() onQueued,
    String? submittedDraft,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  }) async {
    String? token;
    try {
      await prepareMatrixSend(room);
      final target = reply == null
          ? null
          : await room.getEventById(mx.EventId(reply.id));
      if (reply != null && target == null) {
        return ChatSendResult(failureReason: l10n.unknownReason);
      }
      final prepared = kind != DeliveryKind.message
          ? OutgoingText(text)
          : await translationService.prepareOutgoingText(
              session.store.db,
              id,
              text,
              l10n,
            );
      if (prepared.failure case final reason?) {
        return ChatSendResult(failureReason: reason);
      }
      if (session.closed) {
        return ChatSendResult(failureReason: l10n.notConnectedTryAgain);
      }
      token = transactionId ?? session.client.generateUniqueTransactionId();
      final sent = await _database.submit(
        id,
        token,
        () => room.sendTextEvent(
          prepared.text,
          txid: token,
          // Notices are excluded from inbound reply matching to prevent loops.
          msgtype: kind == DeliveryKind.notice
              ? mx.MessageTypes.Notice
              : mx.MessageTypes.Text,
          inReplyTo: target,
          threadRootEventId: threadId.isEmpty ? null : mx.EventId(threadId),
          threadLastEventId: threadId.isEmpty
              ? null
              : kind == DeliveryKind.notice
              ? mx.EventId(threadParent)
              : session.timeline(id).lastThreadEvent(threadId),
          parseCommands: false,
          parseMarkdown: false,
        ),
        draft: submittedDraft,
        onCommitted: onQueued,
        expected: expected,
      );
      if (sent == null) {
        return ChatSendResult(
          queued: await hasLocalEcho(token),
          failureReason: l10n.unknownReason,
        );
      }
      // The server already accepted the message. A local caption failure
      // must not invite the user to resend it.
      try {
        await prepared.saveOriginal(session.store.db, id, sent);
      } catch (error, stack) {
        Logger('MatrixMessaging')
            .warning('Saving original text failed', error, stack);
      }
      return const ChatSendResult(sent: true, queued: true);
    } on MatrixNoEligibleDevice {
      return ChatSendResult(failureReason: l10n.matrixNoEligibleDevice);
    } catch (_) {
      return ChatSendResult(
        queued: await hasLocalEcho(token),
        failureReason: l10n.notConnectedTryAgain,
      );
    }
  }

  Future<ChatAttachResult> _sendMedia(
    AppLocalizations l10n,
    Future<ChatAttachResult> Function(String Function() beginSend) send,
  ) async {
    String? token;
    try {
      await prepareMatrixSend(room);
      // A failed upload has no SDK event to look up. Bind the transaction
      // only once the payload is ready to enter the SDK send queue.
      String beginSend() => token ??=
          transactionId ?? session.client.generateUniqueTransactionId();
      return await send(beginSend);
    } on MatrixNoEligibleDevice {
      return ChatAttachResult(failureReason: l10n.matrixNoEligibleDevice);
    } catch (_) {
      return ChatAttachResult(
        queued: await hasLocalEcho(token),
        error: l10n.notConnectedTryAgain,
      );
    }
  }

  Future<ChatAttachResult> _mediaResult(
    mx.EventId? sent,
    String token,
    AppLocalizations l10n,
  ) async {
    if (sent != null) return const ChatAttachResult(sent: true, queued: true);
    return ChatAttachResult(
      queued: await hasLocalEcho(token),
      failureReason: l10n.unknownReason,
    );
  }

  @override
  Future<ChatAttachResult> sendAttachmentBytes(
    List<int> bytes, {
    String threadId = '',
    String threadParent = '',
    required String fileName,
    required UploadProgress progress,
    required AppLocalizations l10n,
    String? mimeOverride,
    void Function()? onQueued,
  }) => _sendMedia(l10n, (beginSend) async {
    final file = mx.MatrixFile.fromMimeType(
      bytes: Uint8List.fromList(bytes),
      name: fileName,
      mimeType: mimeOverride,
    );
    final token = beginSend();
    final sent = await _database.submit(
      id,
      token,
      () => room.sendFileEvent(
        file,
        txid: token,
        threadRootEventId: threadId.isEmpty ? null : mx.EventId(threadId),
        threadLastEventId: threadId.isEmpty
            ? null
            : session.timeline(id).lastThreadEvent(threadId),
      ),
      onCommitted: onQueued,
      expected: expected,
    );
    return _mediaResult(sent, token, l10n);
  });

  @override
  Future<ChatAttachResult> sendSticker(
    OutgoingSticker sticker, {
    String threadId = '',
    String threadParent = '',
    required AppLocalizations l10n,
    void Function()? onQueued,
  }) => _sendMedia(l10n, (beginSend) async {
    final bytes = sticker.bytes;
    final info = stickerImageHeader(bytes);
    if (info == null && !sticker.asImage) {
      return ChatAttachResult(failureReason: l10n.stickerNeedsImage);
    }
    final db = session.store.db;
    final resource = await db.stickersDao.outgoingStickerResource(sticker);
    final mime = resource.mime;
    final name = 'sticker.${mime.split('/').last}';
    final encryptedRoom = room.encrypted;
    final kind = encryptedRoom
        ? StickerSendKind.matrixEncrypted
        : StickerSendKind.matrix;
    final scope = encryptedRoom ? id : '';
    final cached = await db.stickersDao.stickerLink(
      id: resource.id,
      kind: kind,
      asImage: sticker.asImage,
      scope: scope,
    );
    final String url;
    Map<String, dynamic>? fileInfo;
    if (cached != null) {
      url = cached.url;
      if (encryptedRoom) {
        fileInfo = jsonDecode(cached.fileInfo!) as Map<String, dynamic>;
      }
    } else {
      final file = mx.MatrixFile(bytes: bytes, name: name, mimeType: mime);
      final encrypted = encryptedRoom ? await file.encrypt() : null;
      final uri = await session.client.uploadContent(
        encrypted?.data ?? bytes,
        filename: encrypted == null ? name : 'file',
        contentType: encrypted == null ? mime : 'application/octet-stream',
      );
      url = uri.toString();
      if (encrypted != null) {
        fileInfo = {
          'url': url,
          'v': 'v2',
          'mimetype': mime,
          'iv': encrypted.iv,
          'hashes': {'sha256': encrypted.sha256},
          'key': {
            'alg': 'A256CTR',
            'ext': true,
            'k': encrypted.k,
            'key_ops': ['encrypt', 'decrypt'],
            'kty': 'oct',
          },
        };
      }
      await db.stickersDao.rememberStickerLink(
        id: resource.id,
        kind: kind,
        asImage: sticker.asImage,
        scope: scope,
        url: url,
        uploadedAt: DateTime.now(),
        fileInfo: fileInfo == null ? null : jsonEncode(fileInfo),
      );
    }
    if (room.encrypted != encryptedRoom) {
      return ChatAttachResult(failureReason: l10n.stickerCannotSend);
    }
    final content = <String, dynamic>{
      if (sticker.asImage) 'msgtype': mx.MessageTypes.Image,
      'body': sticker.asImage ? name : '🖼',
      'info': {
        if (info != null) ...{'w': info.width, 'h': info.height},
        'mimetype': mime,
        'size': bytes.length,
      },
      if (fileInfo == null) 'url': url else 'file': fileInfo,
    };
    final token = beginSend();
    final sent = await _database.submit(
      id,
      token,
      () => room.sendEvent(
        content,
        type: sticker.asImage ? mx.EventTypes.Message : mx.EventTypes.Sticker,
        txid: token,
        threadRootEventId: threadId.isEmpty ? null : mx.EventId(threadId),
        threadLastEventId: threadId.isEmpty
            ? null
            : session.timeline(id).lastThreadEvent(threadId),
      ),
      onCommitted: onQueued,
      expected: expected,
    );
    return _mediaResult(sent, token, l10n);
  });

  // Local housekeeping must not turn an accepted edit or redaction into a
  // failed send in the composer.
  Future<void> _clearTranslations(String eventId) async {
    try {
      await session.store.db.translationsDao.deleteTranslations(id, eventId);
    } catch (error, stack) {
      Logger('MatrixMessaging')
          .warning('Removing translations failed', error, stack);
    }
  }

  @override
  Future<bool> retractMessage(String targetId) async {
    try {
      await room.redactEvent(mx.EventId(targetId));
      await _clearTranslations(targetId);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> submitCorrection(
    String targetId,
    String body, {
    required AppLocalizations l10n,
  }) async {
    try {
      await prepareMatrixSend(room);
      if (await room.sendTextEvent(
            body,
            editEventId: mx.EventId(targetId),
            parseCommands: false,
            parseMarkdown: false,
          ) !=
          null) {
        await _clearTranslations(targetId);
        return null;
      }
    } catch (_) {}
    return l10n.unknownReason;
  }

  /// Re-upload attachments so the destination gets its own encryption and
  /// never receives the original event's file keys, mentions or relations.
  @override
  Future<int> forward(
    List<ChatMessage> messages,
    AppLocalizations l10n, {
    String? transcript,
  }) async {
    if (transcript != null &&
        messages.any(
          (m) =>
              m.mediaUrl.isNotEmpty ||
              m.retracted ||
              m.security.decryptionFailed ||
              session.blocks.contains(m.sender),
        )) {
      return 0;
    }
    var count = 0;
    final pacing = BatchPacer();
    try {
      for (final message in messages) {
        await pacing.beforeNext();
        if (session.closed ||
            !room.canSendDefaultMessages ||
            session.blocks.contains(room.directChatMatrixID) ||
            message.retracted ||
            message.security.decryptionFailed ||
            session.blocks.contains(message.sender)) {
          break;
        }
        if (message.mediaUrl.isNotEmpty) {
          final event = await session.rooms
              .room(message.conversationId)
              .getEventById(mx.EventId(message.eventId));
          if (event == null || event.redacted) break;
          final file = await event.downloadAndDecryptAttachment();
          final result = await session.outbox.forward(
            id,
            ForwardContent.file(
              AttachmentContent(
                file.bytes,
                fileName: file.name,
                mimeType: file.mimeType,
              ),
            ),
            l10n,
          );
          if (result == null) break;
        } else {
          if (await session.outbox.forward(
                id,
                ForwardContent.text(transcript ?? message.body),
                l10n,
              ) ==
              null) {
            break;
          }
        }
        count++;
        if (transcript != null) break;
      }
    } catch (_) {
      // Stop at the first failed download or send to preserve ordering.
    }
    return count;
  }

  String? _emoji(mx.Event event) {
    final relation = event.content['m.relates_to'];
    return relation is Map ? relation['key'] as String? : null;
  }

  @override
  Future<List<ReactionGroup>> reactions(String targetId) async {
    final grouped = <String, Set<String>>{};
    for (final e in await session.timeline(id).annotations(targetId)) {
      final emoji = _emoji(e);
      if (emoji != null) (grouped[emoji] ??= {}).add(e.senderId);
    }
    return [
      for (final entry in grouped.entries)
        ReactionGroup(
          emoji: entry.key,
          reactors: entry.value,
          mine: entry.value.contains(session.client.userID),
        ),
    ];
  }

  @override
  Future<bool> toggleReaction(String targetId, String emoji) async {
    try {
      for (final e in await session.timeline(id).annotations(targetId)) {
        if (e.senderId == session.client.userID && _emoji(e) == emoji) {
          return await retractMessage(e.eventId);
        }
      }
      return await room.sendReaction(mx.EventId(targetId), emoji) != null;
    } catch (_) {
      return false;
    }
  }
}
