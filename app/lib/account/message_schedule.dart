// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:logging/logging.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/persistence/account/account_database.dart';

enum ScheduleRepeat {
  once,
  daily,
  weekly,
  monthly;

  /// Advance one local calendar interval. March 31 still follows February 28
  /// when the original monthly plan started on January 31.
  DateTime? nextAfter(DateTime start, DateTime previous) {
    if (this == once) return null;
    final anchor = start.toLocal();
    final from = previous.toLocal();
    if (this == monthly) {
      final last = DateTime(from.year, from.month + 2, 0).day;
      return DateTime(
        from.year,
        from.month + 1,
        anchor.day > last ? last : anchor.day,
        anchor.hour,
        anchor.minute,
      );
    }
    return DateTime(
      from.year,
      from.month,
      from.day + (this == weekly ? 7 : 1),
      anchor.hour,
      anchor.minute,
    );
  }
}

/// A snapshot. Editing or confirming a stale snapshot must never send new text.
class ScheduledMessage {
  ScheduledMessage._(this._entry)
    : at = DateTime.fromMillisecondsSinceEpoch(_entry.scheduledAt!),
      repeat = ScheduleRepeat.values.byName(_entry.repeatMode ?? 'once');

  String get chat => _entry.conversation;
  final OutgoingJob _entry;
  final DateTime at;
  final ScheduleRepeat repeat;
  DateTime get _start => DateTime.fromMillisecondsSinceEpoch(
    _entry.startAt ?? _entry.scheduledAt!,
  );
  String get id => _entry.token;
  String get text => _entry.body;
  bool get needsConfirmation => _entry.review;
}

/// Schedules outgoing messages and flags missed sends for confirmation.
///
/// Only a timer armed before the selected minute may initiate a send.
/// Startup, resume and reconnect never replay missed messages.
class MessageSchedule {
  MessageSchedule(this.db, this._send, this._newId, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AccountDatabase db;
  final Future<bool> Function(OutgoingJob, SendConfirmation?) _send;
  final DateTime Function() _now;
  final String Function() _newId;
  static final _log = Logger('MessageSchedule');
  final _lock = Lock();
  Timer? _timer;
  bool _closed = false;

  void close() {
    _closed = true;
    _timer?.cancel();
  }

  List<ScheduledMessage> _read(List<OutgoingJob> rows) {
    final messages = <ScheduledMessage>[];
    for (final row in rows) {
      try {
        messages.add(ScheduledMessage._(row));
      } catch (error, stack) {
        _log.warning('Cannot read scheduled message', error, stack);
      }
    }
    return messages;
  }

  Stream<List<ScheduledMessage>> watch() =>
      db.outboxDao.watchScheduledMessages().map(_read);

  Future<void> _replace(
    String chat,
    ScheduledMessage? old,
    List<OutgoingJob> replacements, {
    bool allowCleared = false,
  }) async {
    if (old != null && old.chat != chat) {
      throw StateError('Scheduled message changed');
    }
    await db.outboxDao.replaceScheduled(
      chat,
      old?._entry,
      replacements,
      allowCleared: allowCleared,
    );
  }

  Future<void> save(
    OutgoingJob entry,
    DateTime at, {
    ScheduledMessage? replacing,
    ScheduleRepeat repeat = ScheduleRepeat.once,
  }) => _lock.synchronized(() async {
    final chat = entry.conversation;
    if (_closed ||
        chat.trim().isEmpty ||
        !at.isAfter(_now()) ||
        entry.body.trim().isEmpty) {
      throw StateError('Invalid scheduled send');
    }
    if (replacing != null && _confirming.contains((chat, replacing.id))) {
      throw StateError('Message is being sent');
    }
    final start =
        replacing != null &&
            replacing.repeat == repeat &&
            replacing.at.isAtSameMomentAs(at)
        ? replacing._start
        : at;
    await _replace(chat, replacing, [
      entry.copyWith(
        scheduledAt: Value(at.millisecondsSinceEpoch),
        repeatMode: Value(repeat.name),
        startAt: Value(start.millisecondsSinceEpoch),
      ),
    ]);
    await _scan();
  });

  Future<void> delete(ScheduledMessage message) => _lock.synchronized(() async {
    if (_closed) return;
    if (_confirming.contains((message.chat, message.id))) {
      throw StateError('Message is being sent');
    }
    await _replace(message.chat, message, const []);
    await _scan();
  });

  Future<bool> _current(ScheduledMessage message) =>
      db.outboxDao.isCurrent(message._entry);

  final _confirming = <(String, String)>{};

  Future<bool> confirm(
    ScheduledMessage message, [
    SendConfirmation? confirm,
  ]) async {
    if (_closed || !message.needsConfirmation) return false;
    final key = (message.chat, message.id);
    if (!_confirming.add(key)) return false;
    try {
      if (!await _lock.synchronized(() => _current(message)) || _closed) {
        return false;
      }
      // Network and consent waits for one occurrence must not hold the timer.
      if (!await _send(message._entry, confirm)) return false;
      if (!_closed) {
        await _replace(message.chat, message, const [], allowCleared: true);
      }
      return true;
    } on SubmissionFailure {
      // A stale destination or encryption decision leaves the occurrence
      // available for review, just like an unsuccessful transport handoff.
      return false;
    } finally {
      _confirming.remove(key);
    }
  }

  // Advance the series atomically with saving each missed occurrence.
  // A pending copy has no recurrence, so reviewing it never changes the series.
  Future<DateTime?> _advance(ScheduledMessage message, bool sent) async {
    final now = _now();
    final replacements = <OutgoingJob>[];
    var entry = message._entry;
    var at = message.at;
    while (true) {
      if (!sent) {
        replacements.add(
          entry.copyWith(
            review: true,
            repeatMode: const Value(null),
            startAt: const Value(null),
          ),
        );
      }
      final next = message.repeat.nextAfter(message._start, at);
      if (next == null) break;
      at = next;
      entry = entry.copyWith(
        token: _newId(),
        committed: false,
        scheduledAt: Value(at.millisecondsSinceEpoch),
      );
      if (at.isAfter(now)) {
        replacements.add(entry);
        break;
      }
      sent = false;
    }
    await _replace(message.chat, message, replacements, allowCleared: true);
    return message.repeat == ScheduleRepeat.once ? null : at;
  }

  Future<void> refresh() => _run();
  Future<void> _run([DateTime? armed]) async {
    try {
      await _lock.synchronized(() => _scan(armed));
    } catch (error, stack) {
      if (!_closed) {
        _log.warning('Cannot refresh scheduled messages', error, stack);
        _timer?.cancel();
        _timer = Timer(const Duration(seconds: 30), refresh);
      }
    }
  }

  Future<void> _scan([DateTime? armed]) async {
    if (_closed) return;
    _timer?.cancel();
    final messages = _read(await db.outboxDao.activeSchedules());
    DateTime? earliest;
    void consider(DateTime? at) {
      if (at != null && (earliest == null || at.isBefore(earliest!))) {
        earliest = at;
      }
    }

    for (final message in messages) {
      if (_closed) return;
      final now = _now();
      if (message.at.isAfter(now)) {
        consider(message.at);
        break;
      }
      // Clearing a chat also drops its schedule, including while an earlier
      // message in this batch is awaiting the transport.
      if (!await _current(message)) continue;
      if (_closed) return;
      var sent = message._entry.committed;
      final dispatch = _now();
      // The picker selects a calendar minute. Never extend it by a grace
      // period after resume or while waiting on another delivery.
      if (!sent &&
          armed == message.at &&
          !dispatch.isBefore(message.at) &&
          dispatch.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute ==
              message.at.millisecondsSinceEpoch ~/
                  Duration.millisecondsPerMinute) {
        try {
          sent = await _send(message._entry, null);
        } catch (error, stack) {
          _log.warning('Scheduled send needs attention', error, stack);
        }
      }
      if (_closed) return;
      consider(await _advance(message, sent));
    }
    final at = earliest;
    if (_closed || at == null) return;
    final delay = at.difference(_now());
    // Keep browser timers within range and recheck changes to wall time.
    _timer = delay > const Duration(hours: 1)
        ? Timer(const Duration(hours: 1), refresh)
        : Timer(delay, () => unawaited(_run(at)));
  }
}
