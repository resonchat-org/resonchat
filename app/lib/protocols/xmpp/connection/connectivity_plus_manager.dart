// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Real network-availability checks for moxxmpp (replaces AlwaysConnected).

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';

/// [ConnectivityManager] backed by `connectivity_plus`.
class ConnectivityPlusConnectivityManager extends ConnectivityManager {
  ConnectivityPlusConnectivityManager({Connectivity? connectivity})
    : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;
  final _log = Logger('ConnectivityPlusConnectivityManager');
  final List<Completer<void>> _waiters = [];
  StreamSubscription<List<ConnectivityResult>>? _sub;
  Future<void>? _starting;

  /// Fired when connectivity flips from none → some interface.
  final StreamController<void> _becameOnline =
      StreamController<void>.broadcast();
  Stream<void> get becameOnline => _becameOnline.stream;

  /// Fired when connectivity flips from some interface → none.
  final StreamController<void> _becameOffline =
      StreamController<void>.broadcast();
  Stream<void> get becameOffline => _becameOffline.stream;

  /// Fired when the interface changes while staying online (Wi-Fi → cellular).
  /// Conversations pings on every CONNECTIVITY_ACTION for this reason.
  final StreamController<void> _networkChanges =
      StreamController<void>.broadcast();
  Stream<void> get networkChanges => _networkChanges.stream;

  bool _online = true;

  /// Fingerprint of the last online [ConnectivityResult] set. Used so
  /// [networkChanges] only fires when the interface set actually changes —
  /// connectivity_plus often re-emits the same Wi-Fi list, and treating each
  /// echo as CONNECTIVITY_ACTION would reset backoff / schedule pings for no
  /// reason (Conversations only acts on real network transitions).
  String? _onlineFingerprint;

  /// Last network state, optimistic until the first successful probe.
  bool get isOnline => _online;

  Future<void> start() => _starting ??= _start();

  Future<void> _start() async {
    // Subscribe first. A transition during the probe supersedes its snapshot.
    var observed = false;
    final sub = _sub = _connectivity.onConnectivityChanged.listen(
      (results) {
        observed = true;
        final online = _isOnline(results);
        final fingerprint = online ? _fingerprint(results) : null;
        if (online) {
          _resolveWaiters();
          if (!_online) {
            _becameOnline.add(null);
          } else if (_onlineFingerprint != null &&
              fingerprint != _onlineFingerprint) {
            _networkChanges.add(null);
          }
        } else if (_online) {
          _becameOffline.add(null);
        }
        _online = online;
        _onlineFingerprint = fingerprint;
      },
      onError: (Object error) {
        _log.warning('Connectivity notifications unavailable', error);
      },
    );
    try {
      final initial = await _connectivity.checkConnectivity();
      if (observed || sub != _sub) return;
      _online = _isOnline(initial);
      _onlineFingerprint = _online ? _fingerprint(initial) : null;
      if (_online) _resolveWaiters();
    } catch (error) {
      if (observed || sub != _sub) return;
      _log.warning('Initial connectivity check failed', error);
      _online = true;
      _onlineFingerprint = null;
      _resolveWaiters();
    }
  }

  Future<void> stop() async {
    final sub = _sub;
    _sub = null;
    _starting = null;
    _resolveWaiters();
    await sub?.cancel();
  }

  void dispose() {
    unawaited(stop());
    unawaited(_becameOnline.close());
    unawaited(_becameOffline.close());
    unawaited(_networkChanges.close());
  }

  @override
  Future<bool> hasConnection() async => hasConnectionStrict(failOpen: true);

  /// Like [hasConnection], but [failOpen] controls the plugin-error path.
  ///
  /// Login waiters use [failOpen] true so a broken plugin cannot brick sign-in.
  /// The reconnect clock's offline recheck must use false — otherwise a probe
  /// error every 15 s would look like "network restored" and spam connects.
  Future<bool> hasConnectionStrict({bool failOpen = true}) async {
    try {
      final results = await _connectivity.checkConnectivity();
      return _isOnline(results);
    } catch (e) {
      _log.warning('connectivity check failed: $e');
      return failOpen;
    }
  }

  @override
  Future<void> waitForConnection() async {
    final completer = Completer<void>();
    _waiters.add(completer);
    // Register before probing so a restore or stop cannot be missed.
    unawaited(
      hasConnection().then((online) {
        if (online && _waiters.remove(completer)) completer.complete();
      }),
    );
    return completer.future;
  }

  void _resolveWaiters() {
    for (final c in _waiters) {
      if (!c.isCompleted) c.complete();
    }
    _waiters.clear();
  }

  static bool _isOnline(List<ConnectivityResult> results) {
    if (results.isEmpty) return false;
    return results.any((r) => r != ConnectivityResult.none);
  }

  /// Stable key for a result set (order-independent).
  static String _fingerprint(List<ConnectivityResult> results) {
    final names = {
      for (final r in results)
        if (r != ConnectivityResult.none) r.name,
    }.toList()..sort();
    return names.join('|');
  }
}
