// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/domain/messaging/batch_pacer.dart';
import 'package:resonchat/persistence/account/account_database.dart';

/// Serialize transport ownership per conversation and pace reconnect bursts.
/// A blocked conversation pauses without stopping other conversations.
class SendQueue {
  SendQueue(this._dao, this._online, this._send);
  final OutboxDao _dao;
  final bool Function() _online;
  final Future<bool> Function(OutgoingJob) _send;
  final _active = <String>{};
  final _waiting = <String>{};
  final _replays = <String, Future<void>>{};
  final _admission = Lock();
  final _pacing = Lock();
  final _pacer = BatchPacer();
  static final _log = Logger('SendQueue');

  bool _reserve(String id) => _online() && _active.add(id);

  // Keep the backlog check and any new queue write in submission order.
  // A network request or confirmation must never hold the admission lock.
  Future<T?> runIfIdle<T>(
    String id,
    Future<T?> Function() send, {
    Future<void> Function()? enqueue,
  }) async {
    final reserved = await _admission.synchronized(() async {
      if (_online() &&
          !_active.contains(id) &&
          !await _dao.hasPending(id) &&
          _reserve(id)) {
        return true;
      }
      if (enqueue != null) {
        await enqueue();
        wake(id);
      }
      return false;
    });
    if (!reserved) return null;
    try {
      return await send();
    } finally {
      _release(id);
    }
  }

  void _release(String id) {
    _active.remove(id);
    if (_waiting.remove(id)) wake(id);
  }

  void wake(String id) {
    if (!_online()) return;
    if (_active.contains(id)) {
      _waiting.add(id);
    } else {
      unawaited(drain(only: id));
    }
  }

  Future<void> drain({String? only}) async {
    if (!_online()) return;
    try {
      final chats = <String, List<OutgoingJob>>{};
      for (final item in await _dao.pending(only)) {
        (chats[item.conversation] ??= []).add(item);
      }
      // Only the start times share a lock. Uploads and key checks in one
      // conversation must never stall delivery to unrelated recipients.
      final running = {..._replays}
        ..removeWhere((id, _) => only != null && only != id);
      for (final entry in chats.entries) {
        final id = entry.key;
        if (running.containsKey(id)) continue;
        if (!_reserve(id)) {
          _waiting.add(id);
          continue;
        }
        running[id] = _replays[id] = _replay(id, entry.value);
      }
      await Future.wait(running.values);
    } catch (error, stack) {
      if (_online()) _log.warning('Cannot drain outbox', error, stack);
    }
  }

  Future<void> _replay(String id, List<OutgoingJob> items) async {
    try {
      for (final item in items) {
        await _pacing.synchronized(_pacer.beforeNext);
        if (!_online()) return;
        if (!await _dao.isCurrent(item)) continue;
        try {
          if (!await _send(item)) return;
          await _dao.remove(id, item.token);
        } on SubmissionFailure {
          if (!_online()) return;
          await _dao.failPending(item);
        }
      }
      // Another wake may have joined this replay with a newer snapshot.
      if (_online() && await _dao.hasPending(id)) _waiting.add(id);
    } finally {
      _replays.remove(id);
      _release(id);
    }
  }
}
