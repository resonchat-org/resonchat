// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account/account_database.dart';

/// Merge only pending submissions. Scheduled occurrences are invisible until
/// due. A protocol echo supersedes its job even if watchers fire out of order.
Stream<List<ChatMessage>> outgoingTimeline(
  AccountDatabase db,
  String id,
  Stream<List<ChatMessage>> history, {
  required String sender,
  RoomRecipient? Function(String room, String route)? decodeRecipient,
}) => _combine(history, db.outboxDao.watchPending(id), (rows, jobs) {
  if (jobs.isEmpty) return rows;
  final echoes = {
    for (final row in rows)
      if (!row.incoming) ...[row.id, row.eventId],
  };
  // Failed jobs can outlive later deliveries. Preserve protocol history
  // order, including Matrix events whose timestamps are out of order.
  final merged = <ChatMessage>[];
  var index = 0;
  for (final job in jobs) {
    if (echoes.contains(job.token)) continue;
    final item = _pending(
      job,
      sender,
      job.pm == null ? null : decodeRecipient?.call(id, job.pm!),
    );
    while (index < rows.length &&
        (!job.review || !rows[index].timestamp.isAfter(item.timestamp))) {
      merged.add(rows[index++]);
    }
    merged.add(item);
  }
  merged.addAll(rows.skip(index));
  return List.unmodifiable(merged);
});

ChatMessage _pending(OutgoingJob job, String sender, RoomRecipient? recipient) {
  final scheme = job.encrypted == true
      ? EncryptionScheme.megolm
      : EncryptionScheme.values.where((s) => s.label == job.track).firstOrNull;
  return ChatMessage(
    id: 'pending:${job.token}',
    queueToken: job.token,
    privateRecipient: recipient,
    publicRoomMessage: job.pm == publicRoomRoute,
    conversationId: job.conversation,
    sender: sender,
    body: job.body,
    timestamp: DateTime.fromMillisecondsSinceEpoch(job.queuedAt),
    security:
        scheme == null ||
            scheme == EncryptionScheme.plaintext ||
            scheme == EncryptionScheme.unknown
        ? const MessageSecurity.plaintext()
        : MessageSecurity.encrypted(scheme),
    incoming: false,
    sendStatus: job.review
        ? MessageSendStatus.sendFailed
        : MessageSendStatus.waiting,
    threadId: job.thread,
    threadParent: job.parent,
    replyTo: job.replyId ?? '',
    replyBody: job.replyBody ?? '',
    replyAuthor: job.replyAuthor ?? '',
    mediaName: job.hasFile ? job.body : '',
    mediaMime: job.mime ?? '',
  );
}

Stream<MessagePreview?> outgoingPreview(
  AccountDatabase db,
  String id,
  Stream<MessagePreview?> history,
) => _combine(
  history,
  db.outboxDao.watchLastPending(id),
  (last, job) => job == null
      ? last
      : messagePreview(
          body: job.body,
          own: true,
          mediaName: job.hasFile ? job.body : '',
          mediaMime: job.mime ?? '',
          attachment: job.sticker == null ? null : PreviewKind.sticker,
        ),
).distinct();

Stream<R> _combine<A, B, R>(
  Stream<A> history,
  Stream<B> queue,
  R Function(A, B) merge,
) => Stream.multi((controller) {
  late A a;
  late B b;
  var hasHistory = false, hasQueue = false;
  void emit() {
    if (hasHistory && hasQueue) controller.add(merge(a, b));
  }

  final rows = history.listen((value) {
    a = value;
    hasHistory = true;
    emit();
  }, onError: controller.addError);
  final pending = queue.listen(
    (value) {
      b = value;
      hasQueue = true;
      emit();
    },
    onError: controller.addError,
    onDone: controller.close,
  );
  controller.onCancel = () async {
    await Future.wait([rows.cancel(), pending.cancel()]);
  };
});
