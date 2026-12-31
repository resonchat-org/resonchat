// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/calls/calls.dart';

class CallHistoryEntry {
  const CallHistoryEntry({
    required this.id,
    required this.date,
    required this.incoming,
    required this.video,
    this.reason,
    this.duration,
  });
  final String id;
  final DateTime date;
  final bool incoming, video;
  final CallEndReason? reason;
  final int? duration;
}
