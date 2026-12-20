// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/notifications/quiet_hours.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/platform/webrtc/conference.dart';
import 'package:resonchat/platform/webrtc/media.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/avatar/contact_avatar.dart';
import 'package:resonchat/ui/calls/call_history_tile.dart';
import 'package:resonchat/ui/calls/conference_grid.dart';

class CallLayer extends ConsumerStatefulWidget {
  const CallLayer({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<CallLayer> createState() => _CallLayerState();
}

class _CallLayerState extends ConsumerState<CallLayer>
    with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mobileCalls) {
      return;
    }
    final current = calls.current;
    if (current is Conference && state != AppLifecycleState.inactive) {
      (current as Conference).background(state != AppLifecycleState.resumed);
    }
  }

  Timer? _clock;
  CallSession? _ringing;
  late final StreamSubscription<CallSession> _ended;
  Timer? _tone;
  bool _near = false;
  bool _speaker = false;

  void _stopTone() {
    _tone?.cancel();
    _tone = null;
    if (androidCalls) {
      unawaited(
        callChannel.invokeMethod<void>('stopRing').catchError((Object _) {}),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    calls.addListener(_change);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && calls.current != null) _change();
    });
    _ended = calls.ended.listen((call) {
      if (!mounted ||
          AppLock.instance.needsDisguise ||
          call.reason == CallEndReason.normal) {
        return;
      }
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(callOutcome(context.l10n, call.reason, call.incoming)),
        ),
      );
    });
    if (mobileCalls) {
      callChannel.setMethodCallHandler((method) async {
        final call = calls.current;
        if (call == null) return;
        if (method.method == 'near' && mounted) {
          setState(() => _near = method.arguments == true);
        }
        if (method.method == 'routeChanged' && mounted) {
          setState(() {
            _speaker = method.arguments == true;
            _options = [];
          });
        }
        if (method.method == 'interrupted') {
          final paused = method.arguments == true;
          if (!paused && mounted) setState(() => _deviceError = false);
          await call.interrupt(paused);
        }
        if (method.method == 'hangup') await call.hangUp();
        if (method.method == 'mute') await call.setMuted(!call.muted);
      });
    }
  }

  void _change() {
    final call = calls.current;
    if (call == null) {
      _deviceError = false;
      _near = false;
      _speaker = false;
      _options = [];
      _clock?.cancel();
      _clock = null;
    } else {
      _clock ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
    final incoming = call?.state == CallState.incoming ? call : null;
    if (incoming != _ringing) {
      _ringing = incoming;
      _stopTone();
      if (incoming == null) {
        unawaited(AppNotifications.instance.cancelCall());
      } else {
        unawaited(_ring(incoming));
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _ring(CallSession call) async {
    if (await isQuietHoursActive() ||
        _ringing != call ||
        !mounted ||
        AppLock.instance.needsDisguise) {
      return;
    }
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      await AppNotifications.instance.post(
        accountId: call.account.id,
        chatJid: call.room,
        title: call.video
            ? context.l10n.callIncomingVideo
            : context.l10n.callIncoming,
        body: call.peer,
        call: true,
      );
      if (_ringing != call) await AppNotifications.instance.cancelCall();
    }
    if (_ringing != call || !mounted || AppLock.instance.needsDisguise) return;
    if (!androidCalls &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    Future<void> play() async {
      if (!mounted || _ringing != call || AppLock.instance.needsDisguise) {
        _stopTone();
        return;
      }
      try {
        if (androidCalls) {
          await callChannel.invokeMethod<void>('ring');
        } else {
          await SystemSound.play(SystemSoundType.alert);
        }
      } on PlatformException {
        _stopTone();
      }
    }

    _tone = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(play()),
    );
    await play();
  }

  @override
  void dispose() {
    _stopTone();
    WidgetsBinding.instance.removeObserver(this);
    calls.removeListener(_change);
    unawaited(_ended.cancel());
    if (mobileCalls) callChannel.setMethodCallHandler(null);
    _clock?.cancel();
    super.dispose();
  }

  List<rtc.MediaDeviceInfo> _options = [];
  bool _deviceError = false;

  Future<void> _route(CallSession call, Future<void> Function() change) async {
    if (!call.live) return;
    setState(() => _deviceError = false);
    try {
      await change();
    } catch (_) {
      if (mounted && call.live) setState(() => _deviceError = true);
    }
  }

  Future<void> _devices(CallSession call) async {
    if (_options.isNotEmpty) {
      setState(() => _options = []);
      return;
    }
    final routes = androidCalls
        ? await callChannel.invokeListMethod<dynamic>('outputs')
        : null;
    if (!mounted || !call.live) return;
    final devices = routes == null
        ? await rtc.navigator.mediaDevices.enumerateDevices()
        : [
            for (final item in routes)
              rtc.MediaDeviceInfo(
                deviceId: item['id'].toString(),
                kind: 'communication',
                label: switch (item['type']) {
                  1 => context.l10n.callEarpiece,
                  2 => context.l10n.callSpeaker,
                  _ => item['name'] as String,
                },
              ),
          ];
    if (!mounted || !call.live) return;
    setState(
      () => _options = devices
          .where(
            (d) =>
                d.kind == 'communication' ||
                d.kind == 'audiooutput' ||
                ((!kIsWeb || call is Conference) && d.kind == 'audioinput'),
          )
          .toList(),
    );
    if (_options.isEmpty) setState(() => _deviceError = true);
  }

  Future<void> _choose(CallSession call, rtc.MediaDeviceInfo chosen) async {
    setState(() => _options = []);
    if (chosen.kind == 'communication') {
      final speaker = chosen.label == context.l10n.callSpeaker;
      final ok = await callChannel.invokeMethod<bool>(
        'route',
        int.parse(chosen.deviceId),
      );
      if (ok != true) throw StateError('Route unavailable');
      if (mounted && call.live) setState(() => _speaker = speaker);
    } else {
      await call.selectAudioDevice(
        chosen.deviceId,
        input: chosen.kind == 'audioinput',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final call = calls.current;
    final l = context.l10n;
    final colors = Theme.of(context).colorScheme;
    if (call == null || !call.live) {
      return Stack(fit: StackFit.expand, children: [widget.child]);
    }
    final conference = call is Conference ? call as Conference : null;
    final people = conference?.participants ?? const <CallParticipant>[];
    final grid =
        people.isNotEmpty &&
        (conference!.group || people.any((p) => p.video != null));
    if (_near && !_speaker && !grid) {
      return Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          const AbsorbPointer(child: ColoredBox(color: Colors.black)),
        ],
      );
    }
    final chatKey = ChatRef(
      accountId: call.account.id,
      conversationId: call.room,
    ).key;
    final title =
        ref.watch(conversationProvider(chatKey))?.conversationName ?? call.peer;
    final connected = call.connectedAt;
    final status = call.interrupted
        ? l.callInterrupted
        : switch (call.state) {
            CallState.incoming =>
              call.video ? l.callIncomingVideo : l.callIncoming,
            CallState.outgoing => l.callOutgoing,
            CallState.ringing => l.callRinging,
            CallState.connecting => l.callConnecting,
            CallState.connected => formatCallDuration(
              DateTime.now().difference(connected!).inSeconds,
            ),
            CallState.reconnecting => l.callReconnecting,
            CallState.ended => l.callEnded,
          };
    final incoming = call.state == CallState.incoming;
    final mobile = mobileCalls;
    void minimize(bool value) {
      calls.minimized = value;
      calls.refresh();
    }

    final primary = incoming
        ? IconButton.filled(
            tooltip: l.callAccept,
            onPressed: call.accept,
            icon: const Icon(Icons.call),
          )
        : call.canMute
        ? IconButton.filledTonal(
            tooltip: call.muted ? l.callUnmute : l.callMute,
            isSelected: call.muted,
            onPressed: () => call.setMuted(!call.muted),
            icon: Icon(call.muted ? Icons.mic_off : Icons.mic),
          )
        : null;
    final camera =
        conference != null &&
            (call.state == CallState.connected || conference.cameraEnabled)
        ? IconButton.filledTonal(
            tooltip: conference.cameraEnabled
                ? l.callCameraOff
                : l.callCameraOn,
            onPressed: () => conference.setCamera(!conference.cameraEnabled),
            icon: Icon(
              conference.cameraEnabled ? Icons.videocam : Icons.videocam_off,
            ),
          )
        : null;
    final end = IconButton.filled(
      tooltip: incoming ? l.callReject : l.callEnd,
      style: IconButton.styleFrom(
        backgroundColor: colors.error,
        foregroundColor: colors.onError,
      ),
      icon: const Icon(Icons.call_end),
      onPressed: incoming ? call.reject : call.hangUp,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (calls.minimized)
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                margin: const EdgeInsets.only(top: kToolbarHeight),
                constraints: const BoxConstraints(maxWidth: 520),
                child: Card(
                  color: colors.primaryContainer,
                  child: Row(
                    children: [
                      Expanded(
                        child: ListTile(
                          dense: true,
                          title: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            status,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => minimize(false),
                        ),
                      ),
                      ?primary,
                      if (conference?.cameraEnabled == true) ?camera,
                      end,
                    ],
                  ),
                ),
              ),
            ),
          )
        else
          Material(
            color: colors.surface,
            child: SafeArea(
              child: Column(
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: IconButton(
                      tooltip: l.callMinimize,
                      onPressed: () => minimize(true),
                      icon: const Icon(Icons.keyboard_arrow_down),
                    ),
                  ),
                  if (grid && _options.isEmpty) ...[
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      conference.group &&
                              people.length == 1 &&
                              !call.interrupted &&
                              call.state == CallState.connected
                          ? l.callWaiting
                          : status,
                    ),
                    Expanded(child: ConferenceGrid(people)),
                  ] else
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              for (final device in _options)
                                ListTile(
                                  leading: Icon(
                                    device.kind == 'audioinput'
                                        ? Icons.mic
                                        : Icons.headphones,
                                  ),
                                  title: Text(device.label),
                                  onTap: () =>
                                      _route(call, () => _choose(call, device)),
                                ),
                              ContactAvatar(
                                jid: call.peer,
                                chatKey: chatKey,
                                title: title,
                                radius: 48,
                              ),
                              const SizedBox(height: 24),
                              Text(
                                title,
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall,
                              ),
                              if (title != call.peer) Text(call.peer),
                              Text(
                                call.account.label,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              if (call.boundOmemoDevice != null)
                                Text('OMEMO · ${call.boundOmemoDevice}'),
                              const SizedBox(height: 16),
                              Text(
                                status,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_deviceError)
                    Text(
                      call.interrupted ? l.callResumeFailed : l.callDeviceError,
                    ),
                  if (conference?.cameraUnavailable == true)
                    Text(l.callCameraError),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    child: Wrap(
                      spacing: 8,
                      alignment: WrapAlignment.center,
                      runSpacing: 10,
                      children: [
                        ?primary,
                        if (call.interrupted && mobile)
                          IconButton.filled(
                            tooltip: l.callResumeAudio,
                            icon: const Icon(Icons.play_arrow),
                            onPressed: () => _route(call, () async {
                              if (await callChannel.invokeMethod<bool>(
                                    'resumeAudio',
                                  ) !=
                                  true) {
                                throw StateError('Audio still in use');
                              }
                            }),
                          ),
                        ?camera,
                        if (call.state == CallState.connected) ...[
                          if (mobile &&
                              conference != null &&
                              conference.cameraEnabled)
                            IconButton.filledTonal(
                              tooltip: l.callCameraFlip,
                              onPressed: conference.flipCamera,
                              icon: const Icon(Icons.cameraswitch),
                            ),
                          if (mobile)
                            IconButton.filledTonal(
                              tooltip: l.callSpeaker,
                              isSelected: _speaker,
                              onPressed: () => _route(call, () async {
                                final speaker = !_speaker;
                                await rtc.Helper.setSpeakerphoneOn(speaker);
                                if (mounted && call.live) {
                                  setState(() => _speaker = speaker);
                                }
                              }),
                              icon: const Icon(Icons.volume_up),
                            ),
                          if (!mobile || androidCalls)
                            IconButton.filledTonal(
                              tooltip: l.callDevices,
                              onPressed: () =>
                                  _route(call, () => _devices(call)),
                              icon: const Icon(Icons.headphones),
                            ),
                        ],
                        end,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
