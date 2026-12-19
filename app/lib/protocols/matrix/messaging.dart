// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/session.dart';

class MatrixMessaging implements MessagingService {
  MatrixMessaging(this.session, this.id);
  final MatrixSession session;
  final String id;
  mx.Room get room => session.rooms.room(id);

  @override
  Future<void> type(TypingState state) async {
    if (session.closed || !session.sendTypingNotifications) return;
    try {
      await room.setTyping(state == TypingState.composing, timeout: 10000);
    } catch (_) {}
  }

  String? _readMarker;
  @override
  Future<void> markRead(DateTime at) async {
    if (session.closed) return;
    final current = session.room(id);
    final last = current?.lastEvent;
    if (current == null ||
        last == null ||
        !last.status.isSynced ||
        last.originServerTs.isAfter(at) ||
        _readMarker == last.eventId) {
      return;
    }
    _readMarker = last.eventId;
    try {
      // The SDK still sends m.read.private when public receipts are disabled.
      await current.setReadMarker(last.eventId, mRead: last.eventId);
    } catch (_) {
      if (_readMarker == last.eventId) _readMarker = null;
    }
  }

  @override
  Future<void> sendDisplayedForLatest() async {}
  @override
  Future<bool> isUploadAvailable() async => session.client.isLogged();

  @override
  Future<ChatSendResult> sendText(
    String text, {
    required AppLocalizations l10n,
    required void Function() onQueued,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  }) async {
    try {
      requireEncryptionIfNeeded(room);
      final target = reply == null
          ? null
          : await room.getEventById(mx.EventId(reply.id));
      final sent = await room.sendTextEvent(
        text,
        inReplyTo: target,
        parseCommands: false,
        parseMarkdown: false,
      );
      if (sent == null) {
        return ChatSendResult(failureReason: l10n.unknownReason);
      }
      onQueued();
      return const ChatSendResult(sent: true, queued: true);
    } catch (_) {
      return ChatSendResult(failureReason: l10n.notConnectedTryAgain);
    }
  }

  @override
  Future<ChatAttachResult> sendAttachmentBytes(
    List<int> bytes, {
    required String fileName,
    required UploadProgress progress,
    required AppLocalizations l10n,
    String? mimeOverride,
  }) async {
    try {
      requireEncryptionIfNeeded(room);
      final file = mx.MatrixFile.fromMimeType(
        bytes: Uint8List.fromList(bytes),
        name: fileName,
        mimeType: mimeOverride,
      );
      final sent = await room.sendFileEvent(file);
      if (sent == null) {
        return ChatAttachResult(failureReason: l10n.unknownReason);
      }
      return const ChatAttachResult(sent: true, queued: true);
    } catch (_) {
      return ChatAttachResult(error: l10n.notConnectedTryAgain);
    }
  }

  @override
  Future<ChatAttachResult> sendSticker(
    SavedSticker sticker, {
    required AppLocalizations l10n,
  }) => sendAttachmentBytes(
    sticker.image,
    fileName: 'sticker',
    progress: (_, _, _) {},
    l10n: l10n,
  );
  @override
  Future<bool> retractMessage(String targetId) async {
    try {
      await room.redactEvent(mx.EventId(targetId));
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
      requireEncryptionIfNeeded(room);
      if (await room.sendTextEvent(
            body,
            editEventId: mx.EventId(targetId),
            parseCommands: false,
            parseMarkdown: false,
          ) !=
          null) {
        return null;
      }
    } catch (_) {}
    return l10n.unknownReason;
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
