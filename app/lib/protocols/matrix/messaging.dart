// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/messaging/batch_pacer.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_link.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/translate/outgoing_text.dart';
import 'package:resonchat/translate/translation_service.dart';

/// Sends room events and associates local transactions with their server
/// echoes.
class MatrixMessaging implements MessagingService {
  MatrixMessaging(
    this.session,
    this.id, {
    this.transactionId,
    this.autoReply = false,
  });
  final bool autoReply;
  final String? transactionId;

  /// Checks whether this account already owns an event for the queued [token].
  Future<bool> hasLocalEcho(String token) async {
    final event = await session.client.database.getEventById(
      mx.EventId(token),
      room,
    );
    return event != null && event.senderId == session.client.userID;
  }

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
      final prepared = autoReply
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
      // The SDK publishes its own local echo during sendTextEvent.
      if (submittedDraft != null) {
        await session.store.db.clearSentDraft(id, submittedDraft);
      }
      final sent = await room.sendTextEvent(
        prepared.text,
        txid: token,
        // Notices are excluded from inbound reply matching to prevent loops.
        msgtype: autoReply ? mx.MessageTypes.Notice : mx.MessageTypes.Text,
        inReplyTo: target,
        threadRootEventId: threadId.isEmpty ? null : mx.EventId(threadId),
        threadLastEventId: threadId.isEmpty
            ? null
            : autoReply
            ? mx.EventId(threadParent)
            : session.timeline(id).lastThreadEvent(threadId),
        parseCommands: false,
        parseMarkdown: false,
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
      onQueued();
      return const ChatSendResult(sent: true, queued: true);
    } on MatrixNoEligibleDevice {
      return ChatSendResult(failureReason: l10n.matrixNoEligibleDevice);
    } catch (_) {
      return ChatSendResult(
        queued: token != null && await hasLocalEcho(token),
        failureReason: l10n.notConnectedTryAgain,
      );
    }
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
  }) async {
    String? token;
    try {
      await prepareMatrixSend(room);
      final file = mx.MatrixFile.fromMimeType(
        bytes: Uint8List.fromList(bytes),
        name: fileName,
        mimeType: mimeOverride,
      );
      token = transactionId ?? session.client.generateUniqueTransactionId();
      final sent = await room.sendFileEvent(
        file,
        txid: token,
        threadRootEventId: threadId.isEmpty ? null : mx.EventId(threadId),
        threadLastEventId: threadId.isEmpty
            ? null
            : session.timeline(id).lastThreadEvent(threadId),
      );
      if (sent == null) {
        return ChatAttachResult(
          queued: await hasLocalEcho(token),
          failureReason: l10n.unknownReason,
        );
      }
      return const ChatAttachResult(sent: true, queued: true);
    } on MatrixNoEligibleDevice {
      return ChatAttachResult(failureReason: l10n.matrixNoEligibleDevice);
    } catch (_) {
      return ChatAttachResult(
        queued: token != null && await hasLocalEcho(token),
        error: l10n.notConnectedTryAgain,
      );
    }
  }

  @override
  Future<ChatAttachResult> sendSticker(
    OutgoingSticker sticker, {
    String threadId = '',
    String threadParent = '',
    required AppLocalizations l10n,
    void Function()? onQueued,
  }) async {
    final bytes = sticker.bytes;
    String? token;
    try {
      await prepareMatrixSend(room);
      final info = stickerImageHeader(bytes);
      if (info == null && !sticker.asImage) {
        return ChatAttachResult(failureReason: l10n.stickerNeedsImage);
      }
      final db = session.store.db;
      final resource = await db.outgoingStickerResource(sticker);
      final mime = resource.mime;
      final name = 'sticker.${mime.split('/').last}';
      final encryptedRoom = room.encrypted;
      final kind = encryptedRoom
          ? StickerSendKind.matrixEncrypted
          : StickerSendKind.matrix;
      final scope = encryptedRoom ? id : '';
      final cached = await db.stickerLink(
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
        await db.rememberStickerLink(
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
      token = transactionId ?? session.client.generateUniqueTransactionId();
      final sent = await room.sendEvent(
        content,
        type: sticker.asImage ? mx.EventTypes.Message : mx.EventTypes.Sticker,
        txid: token,
        threadRootEventId: threadId.isEmpty ? null : mx.EventId(threadId),
        threadLastEventId: threadId.isEmpty
            ? null
            : session.timeline(id).lastThreadEvent(threadId),
      );
      if (sent == null) {
        return ChatAttachResult(
          queued: await hasLocalEcho(token),
          failureReason: l10n.unknownReason,
        );
      }
      onQueued?.call();
      return const ChatAttachResult(sent: true, queued: true);
    } on MatrixNoEligibleDevice {
      return ChatAttachResult(failureReason: l10n.matrixNoEligibleDevice);
    } catch (_) {
      return ChatAttachResult(
        queued: token != null && await hasLocalEcho(token),
        error: l10n.notConnectedTryAgain,
      );
    }
  }

  // Local housekeeping must not turn an accepted edit or redaction into a
  // failed send in the composer.
  Future<void> _clearTranslations(String eventId) async {
    try {
      await session.store.db.deleteTranslations(id, eventId);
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
          final result = await sendAttachmentBytes(
            file.bytes,
            fileName: file.name,
            mimeOverride: file.mimeType,
            progress: (_, _, _) {},
            l10n: l10n,
          );
          if (!result.sent) break;
        } else {
          await prepareMatrixSend(room);
          final sent = await room.sendTextEvent(
            transcript ?? message.body,
            parseMarkdown: false,
            parseCommands: false,
          );
          if (sent == null) break;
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
