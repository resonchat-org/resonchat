// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/persistence/database.dart';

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

  Map<String, Object?> toJson() => {
    'id': id,
    'at': date.millisecondsSinceEpoch,
    'in': incoming,
    'video': video,
    'reason': reason?.name,
    'duration': ?duration,
  };

  static List<CallHistoryEntry> decode(String? value) {
    if (value == null) return [];
    final Object? decoded;
    try {
      decoded = jsonDecode(value);
    } on FormatException {
      return [];
    }
    if (decoded is! List) return [];
    final entries = <CallHistoryEntry>[];
    for (final item in decoded) {
      if (item case {'id': String id, 'at': int at, 'in': bool incoming}) {
        if (id.isEmpty || at < -8640000000000000 || at > 8640000000000000) {
          continue;
        }
        final duration = item['duration'];
        entries.add(
          CallHistoryEntry(
            id: id,
            date: DateTime.fromMillisecondsSinceEpoch(at),
            incoming: incoming,
            video: item['video'] == true,
            reason: CallEndReason.values
                .where((r) => r.name == item['reason'])
                .firstOrNull,
            duration: duration is int && duration >= 0 ? duration : null,
          ),
        );
      }
    }
    return entries..sort((a, b) => a.date.compareTo(b.date));
  }
}

extension CallHistory on AppDatabase {
  Stream<List<CallHistoryEntry>> watchCalls(String room) =>
      watchMetaValue('calls:$room').map(CallHistoryEntry.decode);

  Future<void> recordCall(CallSession call) => transaction(() async {
    final ended = call.endedAt;
    if (ended == null) return;
    final key = 'calls:${call.room}';
    final entries = CallHistoryEntry.decode(await metaValue(key))
      ..removeWhere((entry) => entry.id == call.id);
    final connected = call.connectedAt;
    entries.add(
      CallHistoryEntry(
        id: call.id,
        date: call.started,
        incoming: call.incoming,
        video: call.video,
        reason: call.reason,
        duration: connected == null
            ? null
            : ended.isBefore(connected)
            ? 0
            : ended.difference(connected).inSeconds,
      ),
    );
    // Completion order can differ from start order.
    entries.sort((a, b) => b.date.compareTo(a.date));
    await setMetaValue(key, jsonEncode(entries.take(100).toList()));
  });
}
