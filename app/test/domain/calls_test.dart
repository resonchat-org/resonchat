// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/logging/log_line.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/platform/webrtc/media.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call_member.dart';
import 'package:resonchat/protocols/xmpp/calls.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/ice_recovery.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/calls/call_settings.dart';
import 'package:resonchat/ui/calls/call_ui.dart';
import 'package:resonchat/ui/home/shell_overlay.dart';
import 'package:resonchat/ui/theme.dart';

class _Call extends CallSession {
  _Call(String accountId)
    : super(
        StoredAccount(
          id: accountId,
          config: const XmppConfig('a@example.org', '', null),
        ),
        'b@example.org',
        'b@example.org',
        '123',
        true,
      );
  final pending = Completer<void>();
  int releases = 0;
  Completer<void>? releasing;
  @override
  Future<void> answer() async {
    await pending.future;
    check();
    update(CallState.connected);
  }

  @override
  Future<void> mute(bool muted) async {
    hardwareMuted = muted;
  }

  bool hardwareMuted = false;
  @override
  Future<void> release(bool signal) async {
    releases++;
    await releasing?.future;
  }
}

class _SlowAudioCall extends _Call {
  _SlowAudioCall() : super('a');
  final startedMute = Completer<void>();
  final finishMute = Completer<void>();
  final changes = <bool>[];

  @override
  Future<void> mute(bool value) async {
    changes.add(value);
    if (!startedMute.isCompleted) {
      startedMute.complete();
      await finishMute.future;
    }
    await super.mute(value);
  }
}

class _MediaCall extends WebRtcCall {
  _MediaCall() : super(_Call('a').account, 'room', 'peer', 'id', false);
  @override
  Future<void> answer() async {}
  @override
  Future<void> release(bool signal) => media.dispose();
}

class _Track extends Fake implements rtc.MediaStreamTrack {
  @override
  bool enabled = true;
  int stops = 0;
  @override
  Future<void> stop() async {
    stops++;
  }
}

class _Stream extends Fake implements rtc.MediaStream {
  final track = _Track();
  int disposals = 0;
  @override
  List<rtc.MediaStreamTrack> getTracks() => [track];
  @override
  List<rtc.MediaStreamTrack> getAudioTracks() => [track];
  @override
  Future<void> dispose() async {
    disposals++;
  }
}

void main() {
  tearDown(() => calls.configure(false, false));
  test('only the advertised HTTPS focus can receive OpenID credentials', () {
    const focus = 'https://calls.example.org/rtc';
    expect(selectFocus(['http://bad', '$focus/'], focus), focus);
    expect(selectFocus([focus], 'https://other.example.org'), isNull);
    expect(
      selectFocus([
        'https://user:pass@host',
        'file:///tmp',
        'https://host?foo',
      ], null),
      isNull,
    );
    expect(selectFocus([], focus), isNull);
  });
  test('MatrixRTC voice membership uses a room-scoped LiveKit focus', () {
    final member = MatrixRtcCallMember.fromJson({
      'application': 'm.call',
      'call_id': '',
      'device_id': 'AB',
      'scope': 'm.room',
      'expires': 30000,
      'm.call.intent': 'voice',
      'focus_active': {
        'type': 'livekit',
        'focus_selection': 'oldest_membership',
      },
      'foci_preferred': [
        {
          'type': 'livekit',
          'livekit_alias': '!a:host',
          'livekit_service_url': 'https://rtc.example.org',
        },
      ],
    }, senderId: '@a:host');
    expect(member.callIntent, MatrixRtcCallIntent.voice);
    expect(member.fociPreferred.single.livekitAlias, '!a:host');
    expect(member.toJson()['m.call.intent'], 'voice');
  });
  test(
    'only a decline referencing the current notification cancels ringing',
    () {
      expect(isRtcDecline('m.rtc.decline'), true);
      expect(isRtcDecline('org.matrix.msc4310.rtc.decline'), true);
      expect(isRtcDecline('m.room.message'), false);
      final relation = {'rel_type': 'm.reference', 'event_id': 'invite'};
      final content = {'m.relates_to': relation};
      expect(declinesNotification(content, 'invite'), true);
      expect(declinesNotification(content, 'different'), false);
      expect(declinesNotification(content, null), false);
      relation['rel_type'] = 'm.replace';
      expect(declinesNotification(content, 'invite'), false);
    },
  );

  test(
    'Jingle preserves termination reasons and distinguishes cancellation',
    () {
      for (final reason in [
        CallEndReason.rejected,
        CallEndReason.busy,
        CallEndReason.network,
        CallEndReason.timeout,
        CallEndReason.identity,
      ]) {
        expect(
          jingleEndReason(jingleTermination(reason, connected: false)),
          reason,
        );
      }
      expect(
        jingleTermination(CallEndReason.normal, connected: false),
        'cancel',
      );
      expect(
        jingleTermination(CallEndReason.normal, connected: true),
        'success',
      );
    },
  );

  test('concurrent hangups wait for a single release', () async {
    calls.configure(true, false);
    final call = _Call('a')..releasing = Completer();
    calls.claim(call);
    final first = call.reject();
    var done = false;
    final second = call.hangUp().then((_) => done = true);
    await Future<void>.delayed(Duration.zero);
    expect(done, false);
    expect(call.endedAt, isNotNull);
    expect(call.reason, CallEndReason.rejected);
    call.releasing!.complete();
    await first;
    await second;
    expect(call.releases, 1);
    expect(calls.current, isNull);
  });

  test('audio focus recovery cannot unmute a pending manual mute', () async {
    calls.configure(true, false);
    final call = _SlowAudioCall();
    calls.claim(call);
    call.update(CallState.connected);
    final mute = call.setMuted(true);
    await call.startedMute.future;
    final pause = call.interrupt(true);
    final resume = call.interrupt(false);
    expect(call.muted, true);
    expect(call.changes, [true]);
    call.finishMute.complete();
    await Future.wait([mute, pause, resume]);
    expect(call.hardwareMuted, true);
    expect(call.changes, everyElement(true));
    await call.hangUp();
  });

  test('hanging up drops a queued audio resume', () async {
    calls.configure(true, false);
    final call = _SlowAudioCall();
    calls.claim(call);
    call.update(CallState.connected);
    final pause = call.interrupt(true);
    await call.startedMute.future;
    final resume = call.interrupt(false);
    await call.hangUp();
    call.finishMute.complete();
    await Future.wait([pause, resume]);
    expect(call.changes, [true]);
  });

  testWidgets(
    'ICE ignores brief drops and waits for signalling before retrying',
    (tester) async {
      calls.configure(true, false);
      final call = _Call('a');
      calls.claim(call);
      var attempts = 0;
      var online = false;
      final recovery = IceRecovery(
        call,
        online: () => online,
        restart: (_) async {
          attempts++;
        },
      );
      recovery.disconnected();
      expect(call.state, CallState.incoming);
      recovery.connected();
      final start = call.connectedAt;
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 2));
      recovery.connected();
      await tester.pump(const Duration(seconds: 12));
      expect(attempts, 0);
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 15));
      expect(attempts, 0);
      online = true;
      await tester.pump(const Duration(seconds: 2));
      expect(attempts, 1);
      recovery.negotiated();
      await tester.pump(const Duration(seconds: 18));
      expect(attempts, 2);
      recovery.connected();
      await tester.pump(const Duration(seconds: 60));
      expect(call.state, CallState.connected);
      expect(call.connectedAt, start);
      await call.hangUp();
    },
  );

  testWidgets(
    'hung ICE restarts and duplicate events do not extend the deadline',
    (tester) async {
      calls.configure(true, true);
      final call = _Call('a');
      calls.claim(call);
      final pending = Completer<void>();
      var restarts = 0;
      final recovery = IceRecovery(
        call,
        online: () => true,
        restart: (current) async {
          restarts++;
          await pending.future;
          expect(current(), false);
        },
      );
      recovery.connected();
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 10));
      expect(restarts, 1);
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 50));
      expect(call.reason, CallEndReason.relayFailed);
      pending.complete();
      await tester.pump();
      recovery.connected();
      expect(call.state, CallState.ended);
      expect(call.releases, 1);
    },
  );

  testWidgets(
    'a previous network cannot finish a restart after recovery or disable',
    (tester) async {
      calls.configure(true, false);
      final call = _Call('a');
      calls.claim(call);
      final pending = Completer<void>();
      var sends = 0;
      final recovery = IceRecovery(
        call,
        online: () => true,
        restart: (current) async {
          await pending.future;
          if (!current()) throw StateError('stale offer');
          sends++;
        },
      );
      recovery.connected();
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 9));
      recovery.connected();
      recovery.disconnected();
      pending.complete();
      await tester.pump();
      expect(sends, 0);
      expect(call.state, CallState.reconnecting);
      calls.configure(false, false);
      await tester.pump(const Duration(seconds: 60));
      expect(sends, 0);
      expect(call.releases, 1);
    },
  );

  test('Jingle simultaneous proposals converge even with an ID collision', () {
    for (final id in ['1', '2', '3']) {
      expect(winsProposal(id, 'a', '2', 'b'), !winsProposal('2', 'b', id, 'a'));
    }
  });
  test(
    'focus changes respect manual mute and never reopen a stopped mic',
    () async {
      calls.configure(true, false);
      final call = _Call('a');
      calls.claim(call);
      call.update(CallState.connected);
      await call.interrupt(true);
      expect(call.hardwareMuted, true);
      await call.setMuted(true);
      await call.interrupt(false);
      expect(call.hardwareMuted, true);
      await call.hangUp();
      await call.interrupt(false);
      expect(call.hardwareMuted, true);
    },
  );
  testWidgets(
    'call controls above the navigator minimize, restore and hang up',
    (tester) async {
      calls.configure(true, false);
      final call = _Call('a');
      calls.claim(call);
      call.update(CallState.connected);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountSessionProvider.overrideWith((ref, id) => null),
            conversationProvider.overrideWith((ref, key) => null),
          ],
          child: MaterialApp(
            theme: AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            builder: (context, child) =>
                ShellOverlay(child: CallLayer(child: child!)),
            home: const Scaffold(body: CallSettings()),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pump();
      expect(call.muted, true);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(callChannel, (method) async {
        if (method.method != 'resumeAudio') return null;
        await call.interrupt(false);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(callChannel, null));
      await call.interrupt(true);
      await tester.pump();
      await tester.tap(find.byTooltip('Resume call audio'));
      await tester.pump();
      expect(call.interrupted, false);
      expect(call.hardwareMuted, true);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pump();
      expect(calls.minimized, true);
      await tester.tap(find.byTooltip('Unmute microphone'));
      await tester.pump();
      expect(call.muted, false);
      call.update(CallState.reconnecting);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pump();
      expect(call.hardwareMuted, true);
      expect(
        tester
            .widget<SwitchListTile>(find.byType(SwitchListTile).last)
            .onChanged,
        isNull,
      );
      await tester.tap(find.textContaining('b@example.org'));
      await tester.pump();
      expect(calls.minimized, false);
      await tester.tap(find.byIcon(Icons.call_end));
      await tester.pumpAndSettle();
      expect(calls.current, isNull);
      expect(
        tester
            .widget<SwitchListTile>(find.byType(SwitchListTile).last)
            .onChanged,
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  test('no preferences or corrupt values never opt in', () async {
    final db = PrefsDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await db.callPolicy(), (false, false));
    await db.setString('calls', 'true');
    expect(await db.callPolicy(), (false, false));
    await db.setCallPolicy(true, true);
    expect(await db.callPolicy(), (true, true));
  });
  test('microphone controls follow capture while still ringing', () async {
    calls.configure(true, false);
    final operations = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(callChannel, (method) async {
      operations.add(method.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(callChannel, null));
    final call = _MediaCall();
    calls.claim(call);
    final stream = _Stream();
    expect(call.canMute, false);
    await call.interrupt(true);
    await call.media.microphone(capture: () async => stream);
    expect(stream.track.enabled, false);
    call.update(CallState.ringing);
    expect(call.canMute, true);
    await call.interrupt(false);
    expect(stream.track.enabled, true);
    await call.setMuted(true);
    expect(stream.track.enabled, false);
    await call.hangUp();
    await call.media.dispose();
    expect(operations, mobileCalls ? ['start', 'stop'] : isEmpty);
    expect(call.canMute, false);
    expect(stream.track.stops, 1);
    expect(stream.disposals, 1);
  });

  test('a microphone returned after disable is immediately closed', () async {
    calls.configure(true, false);
    final call = _MediaCall();
    calls.claim(call);
    final stream = _Stream();
    final capture = Completer<rtc.MediaStream>();
    final requested = Completer<void>();
    final result = call.media.microphone(
      capture: () {
        requested.complete();
        return capture.future;
      },
    );
    await requested.future;
    calls.configure(false, false);
    capture.complete(stream);
    await expectLater(result, throwsStateError);
    expect(stream.track.stops, 1);
    expect(stream.disposals, 1);
  });

  test('disabled calls cannot reach media plugins', () async {
    final call = _Call('a');
    expect(calls.claim(call), false);
    final media = CallMedia(call);
    await expectLater(media.connect({}), throwsStateError);
    await expectLater(media.microphone(), throwsStateError);
  });
  test(
    'disable during answer invalidates old callbacks across re-enable',
    () async {
      calls.configure(true, false);
      final call = _Call('a');
      expect(calls.claim(call), true);
      expect(calls.claim(_Call('b')), false);
      final answering = call.accept();
      calls.configure(false, false);
      calls.configure(true, false);
      call.pending.complete();
      await answering;
      expect(call.state, CallState.ended);
      expect(call.releases, 1);
      expect(calls.current, isNull);
    },
  );
  test(
    'ringing never prompts for a microphone or creates an ICE connection',
    () async {
      calls.configure(true, false);
      final call = _Call('a');
      expect(calls.claim(call), true);
      final media = CallMedia(call);
      await expectLater(media.microphone(), throwsStateError);
      await expectLater(media.connect({}), throwsStateError);
      await call.reject();
    },
  );
  test('a recording reserves the microphone across accounts', () async {
    calls.configure(true, false);
    calls.recording = true;
    expect(calls.claim(_Call('a')), false);
    calls.recording = false;
    final call = _Call('b');
    expect(calls.claim(call), true);
    call.pending.complete();
    await call.accept();
    await call.setMuted(true);
    expect(call.muted, isTrue);
    expect(call.connectedAt, isNotNull);
    await call.hangUp();
    expect(calls.current, isNull);
  });
  test('relay-only never falls back to STUN', () async {
    calls.configure(true, true);
    final call = _Call('a');
    calls.claim(call);
    call.update(CallState.connecting);
    await expectLater(
      CallMedia(call).connect({
        'iceServers': [
          {
            'urls': ['stun:example.org'],
          },
        ],
      }),
      throwsA(CallEndReason.noRelay),
    );
    await call.reject();
  });
  test('suppress call secrets in diagnostic output', () {
    for (final line in [
      '<services xmlns="urn:xmpp:extdisco:2">',
      'candidate:1 1 udp',
      'a=ice-pwd:x',
      'm.call.answer',
      'io.element.call.encryption_keys',
      'openid_token',
      'livekit',
    ]) {
      expect(sensitiveCallData(line), isTrue);
    }
  });
  testWidgets('proxy warning supports both cancel and explicit consent', (
    tester,
  ) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Builder(
          builder: (context) {
            ctx = context;
            return const Scaffold();
          },
        ),
      ),
    );
    expect(await confirmCallPolicy(ctx, proxy: false, enabled: true), true);
    expect(await confirmCallPolicy(ctx, proxy: true, enabled: false), true);
    for (final proceed in [false, true]) {
      final result = confirmCallPolicy(ctx, proxy: true, enabled: true);
      await tester.pumpAndSettle();
      await tester.tap(find.text(proceed ? 'Enable anyway' : 'Cancel'));
      await tester.pumpAndSettle();
      expect(await result, proceed);
    }
  });
}
