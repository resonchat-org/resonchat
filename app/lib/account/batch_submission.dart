// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/messaging/batch_pacer.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';

typedef SendTarget = ({AccountChat row, AccountSession session});

enum BatchStatus { pending, submitted, queued, cancelled, failed, partial }

class BatchResult {
  const BatchResult(this.status, [this.reason]);
  final BatchStatus status;
  final String? reason;
  bool get complete =>
      status == BatchStatus.submitted || status == BatchStatus.queued;
}

/// Keep accepted items out of retries even if a later file fails.
class BatchSubmission {
  BatchSubmission(this.target);
  final SendTarget target;
  bool? encrypted;
  int accepted = 0;
  bool _queued = false;
  BatchResult result = const BatchResult(BatchStatus.pending);

  Future<BatchResult> submit(
    List<OutgoingContent> items, {
    required Future<SubmissionResult> Function(OutgoingContent) send,
    required BatchPacer pacer,
  }) async {
    while (accepted < items.length) {
      await pacer.beforeNext();
      switch (await send(items[accepted])) {
        case Accepted(:final queued):
          _queued |= queued;
          accepted++;
        case Rejected(:final reason):
          return BatchResult(BatchStatus.failed, reason);
        case Cancelled():
          return const BatchResult(BatchStatus.cancelled);
      }
    }
    return BatchResult(_queued ? BatchStatus.queued : BatchStatus.submitted);
  }
}
