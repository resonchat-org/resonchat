// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// App lock + disguise gate (Amarok-Hider SecurityUtil / PrivacyCategory).
// Disguise UI is 2048, not a calendar; PIN digits map to the 4×4 board.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:synchronized/synchronized.dart';

import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/security/vault.dart';

String pinSymbolAt(int row, int col) {
  assert(row >= 0 && row < 4 && col >= 0 && col < 4);
  return kAppLockPinSymbols[row * 4 + col];
}

class AppLock extends ChangeNotifier {
  AppLock._();
  static const delays = [0, 30, 60, 300, 900, 3600, -1];
  int _seconds = 0;
  int get seconds => _seconds;
  DateTime? _deadline;
  Timer? _timer;
  Future<void> setDelay(int seconds) async {
    if (!delays.contains(seconds)) return;
    await appPrefs.setString('lock_delay', '$seconds');
    _seconds = seconds;
    notifyListeners();
  }

  void background() {
    _background = true;
    _visibilityRevision++;
    if (!enabled || locked || _seconds < 0 || _deadline != null) {
      return;
    }
    if (_seconds == 0) return lockNow();
    final delay = Duration(seconds: _seconds);
    _deadline = DateTime.now().add(delay);
    _timer = Timer(delay, lockNow);
  }

  void resume() {
    _background = false;
    final deadline = _deadline;
    _cancelTimer();
    if (deadline != null && !DateTime.now().isBefore(deadline)) {
      lockNow();
    }
  }

  void _cancelTimer() {
    _timer?.cancel();
    _deadline = null;
  }

  static final AppLock instance = AppLock._();

  final _transition = Lock();
  bool _locked = false;
  bool _background = false;
  int _visibilityRevision = 0;
  bool _closing = false;
  bool _changing = false;
  bool _pendingLock = false;
  Future<void> Function()? onClose;
  LockMethod? get method => Vault.instance.method;
  bool get enabled => method != null;
  bool get locked => _locked || _pendingLock;
  // Hide the current runtime until we know which credential was committed.
  bool get pendingLock => _pendingLock;

  Future<void> prepare() async {
    if (_closing) return;
    await Vault.instance.initialize();
    if (_closing) return;
    _locked = !Vault.instance.unlocked;
    notifyListeners();
  }

  Future<void> load(PrefsDatabase prefs) async {
    final delay = int.tryParse(await prefs.getString('lock_delay') ?? '');
    _seconds = delays.contains(delay) ? delay! : 0;
    if (_background) background();
  }

  Future<bool> change({String? current, String? next, LockMethod? method}) =>
      _transition.synchronized(() async {
        if (_locked) {
          return false;
        }
        _changing = true;
        try {
          return await Vault.instance.change(
            current: current,
            next: next,
            method: method,
          );
        } finally {
          _changing = false;
          if (!enabled) _cancelTimer();
          if (_pendingLock) {
            _pendingLock = false;
            lockNow();
          }
          notifyListeners();
          if (_background) background();
        }
      });

  void lockNow() {
    _cancelTimer();
    if (_changing) {
      _pendingLock = true;
      notifyListeners();
      return;
    }
    if (!enabled || _locked) return;
    _locked = true;
    _closing = true;
    notifyListeners();
    unawaited(
      _transition.synchronized(_close).catchError((Object _) {
        // Retry cleanup before allowing another session.
      }),
    );
  }

  Future<void> _close() async {
    await Vault.instance.lock();
    await onClose?.call();
    _closing = false;
  }

  Future<bool> tryUnlock(String input) {
    final revision = _visibilityRevision;
    return _transition.synchronized(() async {
      if (!_locked || _background || input.isEmpty) return false;
      if (method == LockMethod.pin && !isValidAppLockPin(input)) return false;
      if (_closing) await _close();
      if (revision != _visibilityRevision) return false;
      if (!await Vault.instance.unlock(input)) return false;
      if (_background || revision != _visibilityRevision) {
        await Vault.instance.lock();
        return false;
      }
      _locked = false;
      notifyListeners();
      return true;
    });
  }
}
