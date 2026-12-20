// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:synchronized/synchronized.dart';

import 'package:resonchat/domain/account/account.dart';

enum CallState {
  incoming,
  outgoing,
  ringing,
  connecting,
  connected,
  reconnecting,
  ended,
}

enum CallEndReason {
  normal,
  rejected,
  busy,
  timeout,
  elsewhere,
  failed,
  noRelay,
  relayFailed,
  network,
  noFocus,
  authentication,
  identity,
  permission,
}

abstract interface class CallService {
  bool canCall(String conversationId);
  bool get supportsVideo;
  bool ongoing(String conversationId);
  Future<CallSession> startCall(String conversationId, {bool video = false});
  Future<void> dispose();
}

abstract class CallSession {
  CallSession(this.account, this.room, this.peer, this.id, this.incoming)
    : state = incoming ? CallState.incoming : CallState.outgoing;
  final Account account;
  final String room, peer, id;
  final bool incoming;
  bool video = false;
  final started = DateTime.now();
  CallState state;
  bool muted = false;
  DateTime? connectedAt;
  CallEndReason? reason;
  Timer? _deadline;
  int? get boundOmemoDevice => null;
  CallEndReason get deadlineReason => switch (state) {
    CallState.reconnecting =>
      calls.relay ? CallEndReason.relayFailed : CallEndReason.network,
    _ => CallEndReason.timeout,
  };
  bool get live =>
      calls.enabled && calls.current == this && state != CallState.ended;
  void check() {
    if (!live) throw StateError('Call ended');
  }

  void update(CallState next) {
    if (!live) return;
    if (state != next) _deadline?.cancel();
    state = next;
    if (state == CallState.connected) {
      connectedAt ??= DateTime.now();
    } else if (_deadline?.isActive != true) {
      _deadline = Timer(const Duration(seconds: 60), () => end(deadlineReason));
    }
    calls.refresh();
  }

  Future<void> accept() async {
    if (!live || state != CallState.incoming) return;
    update(CallState.connecting);
    await guarded(answer);
  }

  Future<void> guarded(Future<void> Function() action) async {
    if (!live) return;
    try {
      await action();
    } catch (e) {
      await end(e is CallEndReason ? e : CallEndReason.failed);
    }
  }

  Future<void> reject() => end(CallEndReason.rejected);
  Future<void> hangUp() => end(CallEndReason.normal);
  final _audio = Lock();
  bool _interrupted = false;
  bool get interrupted => _interrupted;
  bool get microphoneMuted => muted || _interrupted;
  Future<void> interrupt(bool value) async {
    if (!live || _interrupted == value) return;
    _interrupted = value;
    calls.refresh();
    await syncMicrophone();
  }

  bool get canMute =>
      live && (state == CallState.connected || state == CallState.reconnecting);

  Future<void> setMuted(bool value) async {
    if (!canMute) return;
    muted = value;
    calls.refresh();
    await syncMicrophone();
  }

  // Audio focus events and UI taps can overlap an asynchronous track change.
  // Read both flags inside the lock so a queued resume cannot undo a newer mute.
  Future<void> syncMicrophone() =>
      _audio.synchronized(() => guarded(() => mute(microphoneMuted)));

  Future<void> answer();
  Future<void> mute(bool muted);
  Future<void> selectAudioDevice(String id, {required bool input}) =>
      throw UnsupportedError('Audio device selection unavailable');
  Future<void> release(bool signal);
  DateTime? endedAt;
  final _released = Completer<void>();

  Future<void> end(CallEndReason why, {bool signal = true}) async {
    if (state == CallState.ended) return _released.future;
    _deadline?.cancel();
    reason = why;
    state = CallState.ended;
    endedAt = DateTime.now();
    calls.refresh();
    try {
      await release(signal);
    } catch (_) {
      // Remote hangup can race local teardown.
    } finally {
      calls.done(this);
      _released.complete();
    }
  }
}

class CallController extends ChangeNotifier {
  bool _enabled = false;
  bool get enabled => _enabled;
  bool _relay = false;
  bool get relay => _relay;
  int get generation => policy.value;
  DateTime since = DateTime.now();
  final policy = ValueNotifier<int>(0);
  final entries = ValueNotifier<int>(0);
  void refreshEntries() => entries.value++;
  CallSession? current;
  bool minimized = false;
  bool _recording = false;
  bool get recording => _recording;
  set recording(bool value) {
    if (_recording == value) return;
    _recording = value;
    scheduleMicrotask(() {
      refreshEntries();
      notifyListeners();
    });
  }

  bool get available => enabled && current == null && !recording;
  final _history = StreamController<CallSession>.broadcast();
  Stream<CallSession> get ended => _history.stream;

  void configure(bool enable, bool relayOnly) {
    if (_enabled == enable && _relay == relayOnly) return;
    _enabled = enable;
    _relay = relayOnly;
    since = DateTime.now();
    final active = current;
    if (active != null) unawaited(active.hangUp());
    policy.value++;
    refreshEntries();
    notifyListeners();
  }

  bool claim(CallSession session) {
    if (!available) return false;
    current = session;
    minimized = false;
    refreshEntries();
    session.update(session.state);
    return true;
  }

  void done(CallSession session) {
    if (current != session) return;
    current = null;
    refreshEntries();
    _history.add(session);
    notifyListeners();
  }

  void refresh() => notifyListeners();
}

final calls = CallController();

abstract class AccountCalls implements CallService {
  AccountCalls(this.account);
  final Account account;
  @override
  bool get supportsVideo => false;
  @override
  bool ongoing(String conversationId) => false;
  void availabilityChanged() => calls.refreshEntries();
  bool disposed = false;
  bool claim(CallSession call) => !disposed && calls.claim(call);
  @override
  Future<void> dispose() async {
    disposed = true;
    final current = calls.current;
    if (current?.account.id == account.id) await current!.hangUp();
  }
}
