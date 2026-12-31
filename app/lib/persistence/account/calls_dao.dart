// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/call_history.dart';

class CallsDao extends DatabaseAccessor<AccountDatabase> {
  CallsDao(super.db);

  $CallRecordsTable get _calls => attachedDatabase.callRecords;

  Stream<List<CallHistoryEntry>> watchCalls(String room) =>
      (select(_calls)
            ..where((c) => c.room.equals(room))
            ..orderBy([
              (c) => OrderingTerm.asc(c.started),
              (c) => OrderingTerm.asc(c.id),
            ]))
          .map(
            (row) => CallHistoryEntry(
              id: row.id,
              date: DateTime.fromMillisecondsSinceEpoch(row.started),
              incoming: row.incoming,
              video: row.video,
              reason: row.reason,
              duration: row.duration,
            ),
          )
          .watch();

  Future<void> recordCall(CallSession call) => transaction(() async {
    final ended = call.endedAt;
    if (ended == null || call.id.isEmpty) return;
    final connected = call.connectedAt;
    await into(_calls).insertOnConflictUpdate(
      CallRecord(
        room: call.room,
        id: call.id,
        started: call.started.millisecondsSinceEpoch,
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
    await customStatement(
      'DELETE FROM call_records WHERE rowid IN (SELECT rowid FROM call_records '
      'WHERE room=? ORDER BY started DESC, id DESC LIMIT -1 OFFSET 100)',
      [call.room],
    );
  });

  Future<void> clearCalls(String room) async {
    await (delete(_calls)..where((c) => c.room.equals(room))).go();
  }
}
