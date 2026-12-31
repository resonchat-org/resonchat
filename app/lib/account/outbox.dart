// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:logging/logging.dart';

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/account/message_schedule.dart';
import 'package:resonchat/account/send_queue.dart';
import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/locale_controller.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/auto_reply.dart';
import 'package:resonchat/persistence/global/global_database.dart';

/// Owns account submissions, replay, scheduled sends and automatic replies.
///
/// Stable transaction IDs let a retry reuse the same identifier after a crash.
class Outbox {
  Outbox(this._delivery, this._db, {DateTime Function()? now}) {
    schedule = MessageSchedule(_db, _send, _delivery.newId, now: now);
  }
  final DeliveryAdapter _delivery;
  final AccountDatabase _db;
  late final _queue = SendQueue(
    _db.outboxDao,
    () => online,
    (item, confirm) async => (await _deliver(item, confirm))?.retained == true,
  );
  bool _closed = false, _online = false;
  bool get online => !_closed && _delivery.ready;

  late final MessageSchedule schedule;
  final _replies = AutoReplyEngine(loadAutoReply);

  void close() {
    _closed = true;
    schedule.close();
  }

  void update() {
    final now = online;
    if (now && !_online) {
      unawaited(drain());
      unawaited(schedule.refresh());
    }
    _online = now;
  }

  // Live replies and timed messages use the same transport as queued text.
  // Only ordinary offline sends enter the reconnect queue.
  Future<void> onMessage({
    required String conversationId,
    required String? eventId,
    required String body,
    String thread = '',
    String parent = '',
    String? directPeer,
  }) => _replies.handle(
    conversationId: conversationId,
    eventId: eventId,
    body: body,
    send: (text) async {
      if (!online) return;
      final entry = await _delivery.prepare(
        outgoingJob(
          conversationId,
          _delivery.newId(),
          text,
          language:
              (localeFromPref(await globalDatabase.preferencesDao.locale()) ??
                      resolveAppLocale(PlatformDispatcher.instance.locale))
                  .languageCode,
          thread: thread,
          parent: parent,
          peer: directPeer,
        ),
      );
      if (entry != null) await _send(entry, null, notice: true);
    },
  );

  /// Schedules [text] for [at] with the current conversation settings.
  ///
  /// Returns false if a required plaintext confirmation is unavailable or
  /// declined.
  Future<bool> scheduleText(
    String id,
    String text,
    DateTime at,
    AppLocalizations l, {
    ScheduledMessage? replacing,
    ScheduleRepeat repeat = ScheduleRepeat.once,
    SendConfirmation? confirm,
  }) async {
    if (_closed) throw StateError('Outbox is closed');
    final entry = await _delivery.prepare(
      outgoingJob(id, _delivery.newId(), text, language: l.localeName),
      scheduling: true,
      confirm: confirm,
    );
    if (entry == null || _closed) return false;
    await schedule.save(entry, at, replacing: replacing, repeat: repeat);
    return true;
  }

  /// A forward needs a confirmed count for batch feedback. Do not enqueue
  /// stale source snapshots or report a local echo as server confirmation.
  Future<({String token, String? track})?> forward(
    String id,
    ForwardContent content,
    AppLocalizations l, {
    SendConfirmation? confirm,
  }) async {
    if (content.body.trim().isEmpty || !online) return null;
    return _queue.runIfIdle(id, () async {
      final file = content.attachment;
      final job = await _prepare(
        outgoingJob(
          id,
          _delivery.newId(),
          content.body,
          language: l.localeName,
          hasFile: file != null,
          mime: file?.mimeType,
        ),
      );
      final outcome = await _deliver(
        job,
        confirm,
        kind: DeliveryKind.forward,
        content: file,
      );
      return outcome?.sent == true
          ? (token: job.token, track: job.track)
          : null;
    });
  }

  Future<SubmissionResult> submit(
    String id,
    OutgoingContent content,
    AppLocalizations l, {
    ThreadTarget? thread,
    ChatReplyTarget? reply,
    String? privateRecipient,
    SendConfirmation? confirm,
    UploadProgress? progress,
  }) {
    final result = Completer<SubmissionResult>();
    if (_closed) return Future.value(Rejected(l.notConnectedTryAgain));
    Future<void> run() async {
      try {
        final message = OutgoingMessage(
          (
            accountId: _delivery.accountId,
            conversationId: id,
            token: _delivery.newId(),
          ),
          content,
          thread: thread,
          reply: reply,
          privateRecipient: privateRecipient,
        );
        final job = message.toJob(l);
        if (job.body.trim().isEmpty) {
          result.complete(const Cancelled());
          return;
        }
        void accept() {
          if (!result.isCompleted) result.complete(Accepted(message.id));
        }

        final outcome = await _queue.runIfIdle(
          id,
          () async => _deliver(
            await _prepare(job),
            confirm,
            content: content,
            onQueued: accept,
            progress: progress,
          ),
          confirm: confirm,
          enqueue: () async {
            await _db.outboxDao.enqueue(
              await _prepare(job),
              bytes: content.bytesToSend,
              submittedDraft: content.draft,
            );
            accept();
          },
        );
        if (outcome?.retained == true) accept();
        if (!result.isCompleted) {
          final failure = switch (outcome) {
            null => l.notConnectedTryAgain,
            ChatAttachResult(uploadUnavailable: true) =>
              l.httpUploadUnavailable,
            ChatAttachResult(error: final error?) => l.uploadFailed(error),
            final other => other.failureReason,
          };
          result.complete(
            failure == null ? const Cancelled() : Rejected(failure),
          );
        }
      } on SubmissionFailure catch (failure) {
        if (!result.isCompleted) result.complete(Rejected(failure.label(l)));
      } catch (error, stack) {
        if (!result.isCompleted) {
          result.complete(Rejected(l.notConnectedTryAgain));
        }
        if (!_closed) {
          Logger('Outbox').warning('Submission failed', error, stack);
        }
      }
    }

    unawaited(run());
    return result.future;
  }

  Future<OutgoingJob> _prepare(OutgoingJob job) async {
    if (_closed) throw StateError('Outbox is closed');
    final entry = await _delivery.prepare(job);
    if (_closed || entry == null) throw StateError('Cannot queue message');
    return entry;
  }

  Future<void> drain({
    SendConfirmation? confirm,
    String? only,
    void Function(SubmissionFailure)? onRoomFailure,
  }) =>
      _queue.drain(confirm: confirm, only: only, onRoomFailure: onRoomFailure);

  Future<bool> retry(
    MessagingService service,
    ChatMessage message,
    AppLocalizations l, {
    String? edited,
  }) async =>
      await _queue.runIfIdle(
        message.conversationId,
        () => service.retry(message, l, edited: edited),
      ) ??
      false;

  Future<bool> _send(
    OutgoingJob item,
    SendConfirmation? confirm, {
    bool notice = false,
  }) async =>
      await _queue.runIfIdle(item.conversation, () async {
        final result = await _deliver(
          item,
          confirm,
          kind: notice ? DeliveryKind.notice : DeliveryKind.message,
        );
        return result?.retained == true;
      }) ??
      false;

  Future<ChatSendResult?> _deliver(
    OutgoingJob item,
    SendConfirmation? confirm, {
    DeliveryKind kind = DeliveryKind.message,
    OutgoingContent? content,
    void Function()? onQueued,
    UploadProgress? progress,
  }) async {
    if (!online) return null;
    return _delivery.deliver(
      item,
      kind: kind,
      confirm: confirm,
      isClosed: () => _closed,
      send: (service) => _dispatch(
        item,
        service,
        content: content,
        onQueued: onQueued,
        progress: progress,
      ),
    );
  }

  Future<ChatSendResult> _dispatch(
    OutgoingJob item,
    OutgoingTransport service, {
    OutgoingContent? content,
    void Function()? onQueued,
    UploadProgress? progress,
  }) async {
    if (!online) return const ChatSendResult();
    final l = lookupAppLocalizations(
      localeFromPref(item.language) ??
          resolveAppLocale(PlatformDispatcher.instance.locale),
    );
    final text = item.body;
    final replyId = item.replyId;
    if (item.hasFile) {
      final bytes =
          content?.bytesToSend ??
          await _db.outboxDao.queuedFile(item.conversation, item.token);
      if (bytes == null || !online) return const ChatSendResult();
      final sticker = item.sticker;
      return sticker != null
          ? await service.sendSticker(
              content is StickerContent
                  ? content.sticker
                  : OutgoingSticker.fromJson(jsonDecode(sticker), bytes),
              threadId: item.thread,
              threadParent: item.parent,
              l10n: l,
              onQueued: onQueued,
            )
          : await service.sendAttachmentBytes(
              bytes,
              fileName: text,
              mimeOverride: item.mime,
              threadId: item.thread,
              threadParent: item.parent,
              l10n: l,
              onQueued: onQueued,
              progress: progress ?? (_, _, _) {},
            );
    }
    return service.sendText(
      text,
      l10n: l,
      onQueued: onQueued ?? () {},
      submittedDraft: content?.draft,
      threadId: item.thread,
      threadParent: item.parent,
      reply: replyId == null
          ? null
          : (id: replyId, author: item.replyAuthor!, body: item.replyBody!),
    );
  }
}

extension on OutgoingContent {
  Uint8List? get bytesToSend => switch (this) {
    TextContent() => null,
    AttachmentContent(:final bytes) => bytes,
    StickerContent(:final sticker) => sticker.bytes,
  };

  String? get draft => switch (this) {
    TextContent(:final submittedDraft) => submittedDraft,
    _ => null,
  };
}

extension on OutgoingMessage {
  OutgoingJob toJob(AppLocalizations l) {
    final payload = content;
    final body = switch (payload) {
      TextContent(:final text) => text,
      AttachmentContent(:final fileName) => fileName,
      StickerContent(:final sticker) =>
        sticker.asImage ? l.sendAsImage : l.sendAsSticker,
    };
    return outgoingJob(
      id.conversationId,
      id.token,
      body,
      language: l.localeName,
      thread: thread?.id ?? '',
      parent: thread?.parent ?? '',
      pm: privateRecipient,
      replyId: reply?.id,
      replyAuthor: reply?.author,
      replyBody: reply?.body,
      hasFile: payload.bytesToSend != null,
      mime: payload is AttachmentContent ? payload.mimeType : null,
      sticker: payload is StickerContent
          ? jsonEncode(payload.sticker.toJson())
          : null,
    );
  }
}
