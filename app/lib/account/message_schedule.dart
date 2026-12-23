// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';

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
  ScheduledMessage._(this.chat, this._entry)
    : at = DateTime.fromMillisecondsSinceEpoch(_entry['at'] as int),
      repeat = ScheduleRepeat.values.byName(_entry['repeat'] ?? 'once');

  final String chat;
  final Map<String, dynamic> _entry;
  final DateTime at;
  final ScheduleRepeat repeat;
  DateTime get _start =>
      DateTime.fromMillisecondsSinceEpoch(_entry['start'] ?? _entry['at']);
  String get id => _entry['id'];
  String get text => _entry['text'];
  bool get needsConfirmation => _entry['review'] == true;
}

/// Schedules outgoing messages and flags missed sends for confirmation.
///
/// Only a timer armed before the selected minute may initiate a send.
/// Startup, resume and reconnect never replay missed messages.
class MessageSchedule {
  MessageSchedule(this.db, this._send, this._newId, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppDatabase db;
  final Future<bool> Function(String, Map<String, dynamic>, ChatTrackConfirm?)
  _send;
  final DateTime Function() _now;
  final String Function() _newId;
  static const _prefix = 'scheduled:';
  static final _log = Logger('MessageSchedule');
  final _lock = Lock();
  Timer? _timer;
  bool _closed = false;

  void close() {
    _closed = true;
    _timer?.cancel();
  }

  List<ScheduledMessage> _read(List<MetaData> rows) {
    final messages = <ScheduledMessage>[];
    for (final row in rows) {
      try {
        final chat = row.key.substring(_prefix.length);
        for (final entry in Outbox.decode(row.value)) {
          messages.add(ScheduledMessage._(chat, entry));
        }
      } catch (error, stack) {
        _log.warning('Cannot read scheduled messages', error, stack);
      }
    }
    return messages..sort((a, b) => a.at.compareTo(b.at));
  }

  Stream<List<ScheduledMessage>> watch() =>
      db.watchScheduledMessages().map(_read);

  Future<void> _replace(
    String chat,
    ScheduledMessage? old,
    List<Map<String, dynamic>> replacements, {
    bool allowCleared = false,
  }) => db.transaction(() async {
    final key = '$_prefix$chat';
    final items = Outbox.decode(await db.metaValue(key));
    if (old != null) {
      final i = items.indexWhere((item) => item['id'] == old.id);
      // History can be cleared while the transport is sending. Never
      // resurrect a cleared recurrence or interrupt other chats in the batch.
      if (allowCleared && i < 0) return;
      if (chat != old.chat ||
          i < 0 ||
          jsonEncode(items[i]) != jsonEncode(old._entry)) {
        throw StateError('Scheduled message changed');
      }
      items.removeAt(i);
    }
    final ids = items.map((item) => item['id']).toSet();
    for (final next in replacements) {
      if (!ids.add(next['id'])) {
        throw StateError('Duplicate scheduled transaction');
      }
      items.add(next);
    }
    if (items.isEmpty) {
      await db.deleteMetaValue(key);
    } else {
      await db.setMetaValue(key, jsonEncode(items));
    }
  });

  Future<void> save(
    String chat,
    Map<String, dynamic> entry,
    DateTime at, {
    ScheduledMessage? replacing,
    ScheduleRepeat repeat = ScheduleRepeat.once,
  }) => _lock.synchronized(() async {
    if (_closed ||
        chat.trim().isEmpty ||
        !at.isAfter(_now()) ||
        (entry['text'] as String).trim().isEmpty) {
      throw StateError('Invalid scheduled send');
    }
    if (replacing != null && _confirming.contains((chat, replacing.id))) {
      throw StateError('Message is being sent');
    }
    await _replace(chat, replacing, [
      {
        ...entry,
        'at': at.millisecondsSinceEpoch,
        if (repeat != ScheduleRepeat.once) ...{
          'repeat': repeat.name,
          'start':
              replacing != null &&
                  replacing.repeat == repeat &&
                  replacing.at.isAtSameMomentAs(at)
              ? replacing._start.millisecondsSinceEpoch
              : at.millisecondsSinceEpoch,
        },
      },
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

  Future<bool> _current(ScheduledMessage message) async {
    final items = Outbox.decode(await db.metaValue('$_prefix${message.chat}'));
    return items.any((e) => jsonEncode(e) == jsonEncode(message._entry));
  }

  final _confirming = <(String, String)>{};

  Future<bool> confirm(
    ScheduledMessage message, [
    ChatTrackConfirm? confirm,
  ]) async {
    if (_closed || !message.needsConfirmation) return false;
    final key = (message.chat, message.id);
    if (!_confirming.add(key)) return false;
    try {
      if (!await _lock.synchronized(() => _current(message)) || _closed) {
        return false;
      }
      // Network and consent waits for one occurrence must not hold the timer.
      if (!await _send(message.chat, message._entry, confirm)) return false;
      if (!_closed) {
        await _replace(message.chat, message, const [], allowCleared: true);
      }
      return true;
    } finally {
      _confirming.remove(key);
    }
  }

  // Advance the series atomically with saving each missed occurrence.
  // A pending copy has no recurrence, so reviewing it never changes the series.
  Future<DateTime?> _advance(ScheduledMessage message, bool sent) async {
    final now = _now();
    final replacements = <Map<String, dynamic>>[];
    var entry = message._entry;
    var at = message.at;
    while (true) {
      if (!sent) {
        replacements.add(
          {...entry, 'review': true}
            ..remove('repeat')
            ..remove('start'),
        );
      }
      final next = message.repeat.nextAfter(message._start, at);
      if (next == null) break;
      at = next;
      entry = {...entry, 'id': _newId(), 'at': at.millisecondsSinceEpoch};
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
    final messages = _read(await db.metaEntriesWithPrefix(_prefix));
    DateTime? earliest;
    void consider(DateTime? at) {
      if (at != null && (earliest == null || at.isBefore(earliest!))) {
        earliest = at;
      }
    }

    for (final message in messages) {
      if (_closed) return;
      if (message.needsConfirmation) continue;
      final now = _now();
      if (message.at.isAfter(now)) {
        consider(message.at);
        break;
      }
      // Clearing a chat also drops its schedule, including while an earlier
      // message in this batch is awaiting the transport.
      if (!await _current(message)) continue;
      if (_closed) return;
      var sent = false;
      final dispatch = _now();
      // The picker selects a calendar minute. Never extend it by a grace
      // period after resume or while waiting on another delivery.
      if (armed == message.at &&
          !dispatch.isBefore(message.at) &&
          dispatch.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute ==
              message.at.millisecondsSinceEpoch ~/
                  Duration.millisecondsPerMinute) {
        try {
          sent = await _send(message.chat, message._entry, null);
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
