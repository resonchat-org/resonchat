// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Android process keepalive (lives under lib/platform/, same as other
// MethodChannel / OS-specific Dart): foreground service, battery-optimization
// prompt, and AlarmManager wakeups (Conversations scheduleWakeUpCall).
// Desktop builds no-op — connection liveness is separate (IQ ping).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:logging/logging.dart';

import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';

const _channelName = 'org.resonchat.resonchat/keepalive';

/// AlarmManager-backed [ConnectionWakeScheduler] (Conversations scheduleWakeUpCall).
class AndroidWakeScheduler implements ConnectionWakeScheduler {
  @override
  void setOnWake(void Function(int requestCode)? callback) {
    AndroidKeepAlive.ensureWakeHandler();
    AndroidKeepAlive.onWake = callback;
  }

  @override
  Future<void> schedule(Duration delay, int requestCode) =>
      AndroidKeepAlive.scheduleWake(delay, requestCode);

  @override
  Future<void> cancel(int requestCode) =>
      AndroidKeepAlive.cancelWake(requestCode);
}

/// A null channel means it has not been created yet or this OS predates channels.
typedef AndroidNotificationAccess = ({
  bool enabled,
  bool? connectionEnabled,
  bool canRequest,
  bool posted,
});

/// Starts / stops the Android foreground service that keeps the process alive
/// while enabled accounts exist, and schedules Doze-safe wakeups for reconnect.
class AndroidKeepAlive {
  AndroidKeepAlive._();

  static final _log = Logger('AndroidKeepAlive');
  static const _channel = MethodChannel(_channelName);
  static bool _handlerInstalled = false;
  static void Function(int requestCode)? onWake;
  static Future<void> Function()? onExit;
  static bool _running = false;
  static ({int enabled, int connected})? _lastStatus;

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// True when this platform should run a process keepalive / AlarmManager.
  static bool get isSupported => _supported;

  /// Installs native wake and notification exit callbacks once.
  static void ensureWakeHandler() {
    if (!_supported || _handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onExit') {
        onWake = null;
        _running = false;
        _lastStatus = null;
        await onExit?.call();
      } else if (call.method == 'onWake') {
        final code = call.arguments is Map
            ? (call.arguments as Map)['requestCode'] as int? ?? 0
            : 0;
        onWake?.call(code);
      }
    });
  }

  static Future<AndroidNotificationAccess?> notificationAccess() async {
    if (!_supported) return null;
    try {
      final data = await _channel.invokeMapMethod<String, bool?>(
        'notificationAccess',
      );
      if (data == null) return null;
      return (
        enabled: data['enabled'] == true,
        connectionEnabled: data['connectionEnabled'],
        canRequest: data['canRequest'] == true,
        posted: data['posted'] == true,
      );
    } catch (e, st) {
      _log.fine('notification access check failed', e, st);
      return null;
    }
  }

  static Future<bool> openNotificationSettings({
    required bool connection,
  }) async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('openNotificationSettings', {
            'connection': connection,
          }) ??
          false;
    } catch (e, st) {
      _log.fine('opening notification settings failed', e, st);
      return false;
    }
  }

  /// Starts or refreshes the foreground service. When [enabledAccounts] and
  /// [connectedAccounts] are given they describe every enabled account the
  /// service covers (both XMPP and Matrix). A start without counts keeps the
  /// service's current notification state, or shows the neutral fallback if
  /// no counts have been supplied since the process started.
  static Future<void> start({
    int? enabledAccounts,
    int? connectedAccounts,
  }) async {
    if (!_supported) return;
    ensureWakeHandler();
    final status = enabledAccounts != null && connectedAccounts != null
        ? (enabled: enabledAccounts, connected: connectedAccounts)
        : null;
    try {
      await _channel.invokeMethod<void>('start', {
        if (status != null) 'enabledAccounts': status.enabled,
        if (status != null) 'connectedAccounts': status.connected,
      });
      _running = true;
      if (status != null) _lastStatus = status;
    } catch (e, st) {
      _log.warning('keepalive start failed: $e', e, st);
    }
  }

  /// Refreshes connection counts on an already-running notification.
  ///
  /// This never starts the service: updates arriving after lock, logout or a
  /// final account removal are ignored. Repeated identical counts are not
  /// sent again.
  static Future<void> updateStatus({
    required int enabledAccounts,
    required int connectedAccounts,
  }) async {
    if (!_supported || !_running) return;
    final next = (enabled: enabledAccounts, connected: connectedAccounts);
    if (next == _lastStatus) return;
    _lastStatus = next;
    try {
      await _channel.invokeMethod<void>('updateStatus', {
        'enabledAccounts': next.enabled,
        'connectedAccounts': next.connected,
      });
    } catch (e, st) {
      _log.warning('keepalive status update failed: $e', e, st);
    }
  }

  static Future<void> stop() async {
    if (!_supported) return;
    _running = false;
    _lastStatus = null;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (e, st) {
      _log.warning('keepalive stop failed: $e', e, st);
    }
  }

  /// Conversations [scheduleWakeUpCall]: wake after [delay] for [requestCode].
  static Future<void> scheduleWake(Duration delay, int requestCode) async {
    if (!_supported) return;
    ensureWakeHandler();
    try {
      await _channel.invokeMethod<void>('scheduleWake', {
        'millis': delay.inMilliseconds.clamp(1, 24 * 60 * 60 * 1000),
        'requestCode': requestCode,
      });
    } catch (e, st) {
      _log.fine('scheduleWake failed: $e', e, st);
    }
  }

  static Future<void> cancelWake(int requestCode) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('cancelWake', {
        'requestCode': requestCode,
      });
    } catch (e, st) {
      _log.fine('cancelWake failed: $e', e, st);
    }
  }

  /// Opens the system dialog to ignore battery optimizations when not already
  /// exempt. No-op on desktop / when already ignoring.
  static Future<bool> requestIgnoreBatteryOptimizations() async {
    if (!_supported) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'requestIgnoreBatteryOptimizations',
      );
      return result ?? false;
    } catch (e, st) {
      _log.warning('battery opt request failed: $e', e, st);
      return false;
    }
  }

  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!_supported) return true;
    try {
      final result = await _channel.invokeMethod<bool>(
        'isIgnoringBatteryOptimizations',
      );
      return result ?? false;
    } catch (e, st) {
      _log.warning('battery opt check failed: $e', e, st);
      return false;
    }
  }
}
