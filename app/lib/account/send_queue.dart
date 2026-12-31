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
  final Future<bool> Function(OutgoingJob, SendConfirmation?) _send;
  final _active = <String>{};
  final _waiting = <String, SendConfirmation?>{};
  final _admission = Lock();
  final _replay = Lock();
  final _pacer = BatchPacer();
  static final _log = Logger('SendQueue');

  bool _reserve(String id) => _online() && _active.add(id);

  // Keep the backlog check and any new queue write in submission order.
  // A network request or confirmation must never hold the admission lock.
  Future<T?> runIfIdle<T>(
    String id,
    Future<T?> Function() send, {
    Future<void> Function()? enqueue,
    SendConfirmation? confirm,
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
        _wake(id, confirm);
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
    if (_waiting.containsKey(id)) _wake(id, _waiting.remove(id));
  }

  void _wake(String id, SendConfirmation? confirm) {
    if (!_online()) return;
    if (_active.contains(id)) {
      _waiting[id] ??= confirm;
    } else {
      unawaited(drain(only: id, confirm: confirm));
    }
  }

  Future<void> drain({
    SendConfirmation? confirm,
    String? only,
    void Function(SubmissionFailure)? onRoomFailure,
  }) => _replay.synchronized(() async {
    if (!_online()) return;
    try {
      final paused = <String>{};
      for (final item in await _dao.pending(only)) {
        final id = item.conversation;
        if (paused.contains(id)) continue;
        if (!_online()) return;
        if (!_reserve(id)) {
          _waiting[id] ??= confirm;
          paused.add(id);
          continue;
        }
        try {
          await _pacer.beforeNext();
          if (!_online()) return;
          if (!await _dao.isCurrent(item)) continue;
          if (await _send(item, confirm)) {
            // Also covers an already existing echo discovered during replay.
            await _dao.remove(id, item.token);
          } else {
            paused.add(id);
          }
        } on SubmissionFailure catch (failure) {
          paused.add(id);
          onRoomFailure?.call(failure);
        } catch (error, stack) {
          paused.add(id);
          if (_online()) {
            _log.warning('Deferred send needs attention', error, stack);
          }
        } finally {
          _release(id);
        }
      }
    } catch (error, stack) {
      if (_online()) _log.warning('Cannot drain outbox', error, stack);
    }
  });
}
