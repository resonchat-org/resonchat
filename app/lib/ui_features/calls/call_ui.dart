// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:animations/animations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/notifications/quiet_hours.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/platform/webrtc/conference.dart';
import 'package:resonchat/platform/webrtc/media.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';
import 'package:resonchat/ui_features/calls/call_history_tile.dart';
import 'package:resonchat/ui_features/calls/conference_grid.dart';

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
  CallSession? _autoSpeaker;
  List<rtc.MediaDeviceInfo> _options = [];
  bool _deviceError = false;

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
          AppLock.instance.locked ||
          call.reason == CallEndReason.normal) {
        return;
      }
      final message = callOutcome(context.l10n, call.reason, call.incoming);
      switch (call.reason) {
        case CallEndReason.failed ||
            CallEndReason.noRelay ||
            CallEndReason.relayFailed ||
            CallEndReason.network ||
            CallEndReason.noFocus ||
            CallEndReason.authentication ||
            CallEndReason.identity ||
            CallEndReason.permission:
          AppNotice.of(context).error(message);
        default:
          AppNotice.of(context).info(message);
      }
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
      _autoSpeaker = null;
      _clock?.cancel();
      _clock = null;
    } else {
      _clock ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
      // Nagram uses the speaker for video calls by default.
      if (mobileCalls &&
          call.video &&
          call.connectedAt != null &&
          _autoSpeaker != call) {
        _autoSpeaker = call;
        unawaited(
          rtc.Helper.setSpeakerphoneOn(true)
              .then((_) {
                if (mounted && calls.current == call) {
                  setState(() => _speaker = true);
                }
              })
              .catchError((Object _) {}),
        );
      }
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
        AppLock.instance.locked) {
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
    }
    if (_ringing != call || !mounted || AppLock.instance.locked) return;
    if (!androidCalls &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    Future<void> play() async {
      if (!mounted || _ringing != call || AppLock.instance.locked) {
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

  String _statusText(
    BuildContext context,
    CallSession call,
    AppLocalizations l,
  ) {
    final connected = call.connectedAt;
    if (call.interrupted) return l.callInterrupted;
    return switch (call.state) {
      CallState.incoming => call.video ? l.callIncomingVideo : l.callIncoming,
      CallState.outgoing => l.callOutgoing,
      CallState.ringing => l.callRinging,
      CallState.connecting => l.connecting,
      CallState.connected => formatCallDuration(
        DateTime.now().difference(connected!).inSeconds,
      ),
      CallState.reconnecting => l.callReconnecting,
      CallState.ended => l.callEnded,
    };
  }

  Widget _avatar(
    BuildContext context,
    CallSession call,
    String title,
    ChatRef chat,
    double radius,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.primary.withValues(alpha: 0.16),
            border: Border.all(color: scheme.onSurface.withValues(alpha: 0.10)),
          ),
          child: ChatAvatar(
            chat,
            isGroup: call is Conference && (call as Conference).group,
            title: title,
            radius: radius,
          ),
        ),
        if (call.microphoneMuted)
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.surfaceContainerHighest,
                border: Border.all(color: scheme.surface, width: 2),
              ),
              child: Icon(
                Icons.mic_off,
                size: radius * 0.27,
                color: scheme.onSurface,
              ),
            ),
          ),
      ],
    );
  }

  Widget _identity(
    BuildContext context,
    CallSession call,
    AppLocalizations l,
    String title,
    ChatRef chat,
    String status, {
    required bool compact,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = call.state == CallState.connected;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _avatar(context, call, title, chat, compact ? 72 : 102),
        SizedBox(height: compact ? 18 : 28),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: scheme.onSurface,
            ),
          ),
        ),
        if (title != call.peer) ...[
          const SizedBox(height: 4),
          Text(
            call.peer,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          status,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
            color: duration
                ? scheme.onSurface.withValues(alpha: 0.92)
                : scheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (call.boundOmemoDevice != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: 0.10),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline, size: 15, color: scheme.primary),
                const SizedBox(width: 5),
                Text(
                  'OMEMO',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '${call.boundOmemoDevice}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (title != call.account.label) ...[
          const SizedBox(height: 10),
          Text(
            call.account.label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  Widget _actionButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String tooltip,
    required VoidCallback? onTap,
    bool selected = false,
    bool danger = false,
    bool answer = false,
    double size = 58,
    bool showLabel = true,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background = danger
        ? scheme.error
        : answer
        ? scheme.primary
        : selected
        ? scheme.primaryContainer
        : scheme.surfaceContainerHighest.withValues(alpha: 0.72);
    final foreground = danger
        ? scheme.onError
        : answer
        ? scheme.onPrimary
        : selected
        ? scheme.onPrimaryContainer
        : scheme.onSurface;
    final button = Tooltip(
      message: tooltip,
      child: Material(
        color: background,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox.square(
            dimension: size,
            child: Icon(icon, color: foreground, size: size * 0.44),
          ),
        ),
      ),
    );
    if (!showLabel) return button;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        button,
        const SizedBox(height: 7),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.max(size, 68)),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.90),
            ),
          ),
        ),
      ],
    );
  }

  Widget _controls(
    BuildContext context, {
    required CallSession call,
    required Conference? conference,
    required AppLocalizations l,
    required bool desktop,
    required bool mobile,
    required bool incoming,
    required bool showDevices,
    required bool canVideoControls,
    required bool videoEnabled,
    required bool showResume,
    required VoidCallback minimize,
    required VoidCallback reject,
    required VoidCallback answer,
    required VoidCallback hangUp,
    required Future<void> Function() toggleSpeaker,
    required Future<void> Function() resumeAudio,
  }) {
    final size = desktop ? 56.0 : 58.0;
    final end = _actionButton(
      context,
      icon: Icons.call_end,
      label: l.callActionEnd,
      tooltip: incoming ? l.callReject : l.callEnd,
      danger: true,
      size: size,
      showLabel: true,
      onTap: incoming ? reject : hangUp,
    );
    if (incoming) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _actionButton(
            context,
            icon: Icons.call_end,
            label: l.callReject,
            tooltip: l.callReject,
            danger: true,
            size: desktop ? 60 : 68,
            onTap: reject,
          ),
          SizedBox(width: desktop ? 36 : 52),
          _actionButton(
            context,
            icon: Icons.call,
            label: l.callAccept,
            tooltip: l.callAccept,
            answer: true,
            size: desktop ? 60 : 68,
            onTap: answer,
          ),
        ],
      );
    }

    final muted = call.muted;
    final mute = call.canMute
        ? _actionButton(
            context,
            icon: muted ? Icons.mic_off : Icons.mic,
            label: muted ? l.callActionUnmute : l.callActionMute,
            tooltip: muted ? l.callUnmute : l.callMute,
            selected: muted,
            size: size,
            onTap: () => unawaited(call.setMuted(!call.muted)),
          )
        : null;
    final camera = canVideoControls
        ? _actionButton(
            context,
            icon: videoEnabled ? Icons.videocam : Icons.videocam_off,
            label: videoEnabled ? l.callActionCameraOff : l.callActionCamera,
            tooltip: videoEnabled ? l.callCameraOff : l.callCameraOn,
            selected: !videoEnabled,
            size: size,
            onTap: () => _route(call, () async {
              if (conference != null) {
                await conference.setCamera(!conference.cameraEnabled);
              } else {
                await call.setCamera(!call.cameraEnabled);
              }
              if (mounted) setState(() {});
            }),
          )
        : null;
    final speaker = _actionButton(
      context,
      icon: Icons.volume_up,
      label: l.callSpeaker,
      tooltip: l.callSpeaker,
      selected: _speaker,
      size: size,
      onTap: () => unawaited(toggleSpeaker()),
    );
    final devices = showDevices && desktop
        ? _actionButton(
            context,
            icon: Icons.headphones,
            label: l.callActionDevices,
            tooltip: l.callDevices,
            selected: _options.isNotEmpty,
            size: size,
            onTap: () => _route(call, () => _devices(call)),
          )
        : null;
    final resume = showResume
        ? _actionButton(
            context,
            icon: Icons.play_arrow,
            label: l.callResumeAudio,
            tooltip: l.callResumeAudio,
            size: size,
            onTap: () => unawaited(resumeAudio()),
          )
        : null;

    if (desktop) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?camera,
          if (camera != null) const SizedBox(width: 8),
          ?resume,
          if (resume != null) const SizedBox(width: 8),
          end,
          const SizedBox(width: 8),
          ?mute,
          if (mute != null) const SizedBox(width: 8),
          ?devices,
        ],
      );
    }

    final buttons = <Widget>[?resume, speaker, ?camera, ?mute, end];
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (final button in buttons) Flexible(child: button)],
    );
  }

  Widget _deviceMenu(
    BuildContext context, {
    required CallSession call,
    required bool desktop,
    required AppLocalizations l,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: EdgeInsets.only(bottom: desktop ? 100 : 130),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 330),
          child: Material(
            color: scheme.surfaceContainerHigh,
            elevation: 10,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
                    child: Row(
                      children: [
                        Icon(Icons.headphones, color: scheme.primary),
                        const SizedBox(width: 10),
                        Text(
                          l.callDevices,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ],
                    ),
                  ),
                  for (final device in _options)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        device.kind == 'audioinput'
                            ? Icons.mic
                            : Icons.headphones,
                        color: scheme.onSurfaceVariant,
                      ),
                      title: Text(device.label),
                      onTap: () => _route(call, () => _choose(call, device)),
                    ),
                  if (_deviceError)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                      child: Text(
                        l.callDeviceError,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.error),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _errors(
    BuildContext context,
    CallSession call,
    Conference? conference,
  ) {
    final l = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final errors = <String>[
      if (_deviceError)
        call.interrupted ? l.callResumeFailed : l.callDeviceError,
      if (conference?.cameraUnavailable == true || call.cameraUnavailable)
        l.callCameraError,
    ];
    if (errors.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.errorContainer.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              errors.join('\n'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onErrorContainer),
            ),
          ),
        ),
      ),
    );
  }

  Widget _minimized(
    BuildContext context, {
    required CallSession call,
    required String title,
    required String status,
    required ChatRef chat,
    required AppLocalizations l,
    required VoidCallback minimize,
    required VoidCallback end,
    required VoidCallback reject,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final incoming = call.state == CallState.incoming;
    final muted = call.muted;
    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Material(
              elevation: 8,
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(30),
              clipBehavior: Clip.antiAlias,
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => minimize(),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
                        child: Row(
                          children: [
                            ChatAvatar(
                              chat,
                              title: title,
                              isGroup:
                                  call is Conference &&
                                  (call as Conference).group,
                              radius: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(color: scheme.onSurface),
                                  ),
                                  Text(
                                    status,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (!incoming && call.canMute)
                    IconButton(
                      tooltip: muted ? l.callUnmute : l.callMute,
                      icon: Icon(muted ? Icons.mic_off : Icons.mic),
                      onPressed: () => unawaited(call.setMuted(!call.muted)),
                    ),
                  IconButton(
                    tooltip: incoming ? l.callReject : l.callEnd,
                    color: scheme.error,
                    icon: const Icon(Icons.call_end),
                    onPressed: incoming ? reject : end,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _callContent(
    BuildContext context, {
    required CallSession call,
    required Conference? conference,
    required List<CallParticipant> people,
    required bool grid,
    required String title,
    required String status,
    required ChatRef chat,
    required AppLocalizations l,
    required bool desktop,
    required bool incoming,
    required bool canVideoControls,
    required bool videoEnabled,
    required bool showDevices,
    required rtc.MediaStream? remoteStream,
    required rtc.MediaStream? localStream,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    void minimize() {
      calls.minimized = true;
      calls.refresh();
    }

    void reject() => unawaited(call.reject());
    void answer() => unawaited(call.accept());
    void hangUp() => unawaited(call.hangUp());
    Future<void> toggleSpeaker() => _route(call, () async {
      final speaker = !_speaker;
      await rtc.Helper.setSpeakerphoneOn(speaker);
      if (mounted && call.live) setState(() => _speaker = speaker);
    });
    Future<void> resumeAudio() async {
      if (await callChannel.invokeMethod<bool>('resumeAudio') != true) {
        throw StateError('Audio still in use');
      }
    }

    final controls = _controls(
      context,
      call: call,
      conference: conference,
      l: l,
      desktop: desktop,
      mobile: !desktop,
      incoming: incoming,
      showDevices: showDevices,
      canVideoControls: canVideoControls,
      videoEnabled: videoEnabled,
      showResume: call.interrupted,
      minimize: minimize,
      reject: reject,
      answer: answer,
      hangUp: hangUp,
      toggleSpeaker: toggleSpeaker,
      resumeAudio: resumeAudio,
    );
    final errors = _errors(context, call, conference);
    final topBar = Align(
      alignment: AlignmentDirectional.topStart,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Material(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.52),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: IconButton(
            tooltip: l.callMinimize,
            color: scheme.onSurface,
            onPressed: minimize,
            icon: const Icon(Icons.keyboard_arrow_down),
          ),
        ),
      ),
    );
    final identity = _identity(
      context,
      call,
      l,
      title,
      chat,
      status,
      compact: desktop,
    );
    final gradientTop = scheme.surface.withValues(alpha: 0.65);
    final gradientBottom = scheme.surface.withValues(alpha: 0.88);
    final shadowColor = scheme.surface.withValues(alpha: 0.72);

    Widget stage() {
      if (grid) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 60, 20, 10),
              child: Column(
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    conference!.group &&
                            people.length == 1 &&
                            !call.interrupted &&
                            call.state == CallState.connected
                        ? l.callWaiting
                        : status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: ConferenceGrid(people)),
          ],
        );
      }
      if (remoteStream != null) {
        return Stack(
          fit: StackFit.expand,
          children: [
            _CallStreamView(stream: remoteStream),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      gradientTop,
                      Colors.transparent,
                      Colors.transparent,
                      gradientBottom,
                    ],
                    stops: const [0, 0.22, 0.68, 1],
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: EdgeInsets.only(
                  top: (desktop ? 22 : MediaQuery.paddingOf(context).top + 64),
                  left: 56,
                  right: 56,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: scheme.onSurface,
                        shadows: [Shadow(color: shadowColor, blurRadius: 12)],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.86),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      }
      return Padding(
        padding: EdgeInsets.only(
          top: desktop ? 20 : MediaQuery.paddingOf(context).top + 42,
          bottom: desktop ? 96 : 132,
        ),
        child: Center(child: SingleChildScrollView(child: identity)),
      );
    }

    final showFlip = videoEnabled && (call.video || !desktop);
    final flipAction = showFlip
        ? _actionButton(
            context,
            icon: Icons.cameraswitch,
            label: l.callActionFlip,
            tooltip: l.callCameraFlip,
            size: 44,
            showLabel: false,
            onTap: () => _route(call, () async {
              if (conference != null) {
                await conference.flipCamera();
              } else {
                await call.flipCamera();
              }
              if (mounted) setState(() {});
            }),
          )
        : null;
    final body = Stack(
      fit: StackFit.expand,
      children: [
        stage(),
        if (flipAction != null)
          Positioned(
            top: desktop ? 18 : MediaQuery.paddingOf(context).top + 70,
            right: desktop ? 18 : 16,
            child: flipAction,
          ),
        if (localStream != null && call.cameraEnabled && !grid)
          Positioned(
            top: desktop
                ? (flipAction == null ? 18 : 76)
                : MediaQuery.paddingOf(context).top +
                      (flipAction == null ? 70 : 126),
            right: desktop ? 18 : 16,
            child: _LocalVideo(
              stream: localStream,
              mirror: call.frontCamera,
              desktop: desktop,
            ),
          ),
        if (_options.isNotEmpty)
          Positioned.fill(
            child: _deviceMenu(context, call: call, desktop: desktop, l: l),
          ),
        if (!incoming)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                12,
                0,
                12,
                desktop ? 18 : MediaQuery.paddingOf(context).bottom + 18,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [errors, controls],
              ),
            ),
          ),
        if (incoming)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                desktop ? 26 : MediaQuery.paddingOf(context).bottom + 30,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [errors, controls],
              ),
            ),
          ),
        topBar,
      ],
    );

    if (desktop) {
      return LayoutBuilder(
        builder: (context, bounds) {
          final width = math.min(720.0, bounds.maxWidth - 48);
          final height = math.min(540.0, bounds.maxHeight - 48);
          return Center(
            child: SizedBox(
              width: width,
              height: height,
              child: Material(
                elevation: 14,
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppDimens.cardRadius),
                clipBehavior: Clip.antiAlias,
                child: _CallBackground(child: body),
              ),
            ),
          );
        },
      );
    }
    return _CallBackground(child: body);
  }

  @override
  Widget build(BuildContext context) {
    final call = calls.current;
    final active = call != null && call.live;
    final baseScheme = Theme.of(context).colorScheme;
    final mobile = mobileCalls;
    Widget transition(
      Widget child,
      Animation<double> primary,
      Animation<double> secondary,
    ) => SharedAxisTransition(
      animation: primary,
      secondaryAnimation: secondary,
      transitionType: mobile
          ? SharedAxisTransitionType.vertical
          : SharedAxisTransitionType.scaled,
      fillColor: mobile ? baseScheme.surface : Colors.transparent,
      child: child,
    );
    if (!active) {
      return Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: PageTransitionSwitcher(
                duration: motionDuration(context, kMotionBase),
                layoutBuilder: pageTransitionLayout(
                  alignment: Alignment.center,
                ),
                transitionBuilder: transition,
                child: const SizedBox.shrink(key: ValueKey('no-call')),
              ),
            ),
          ),
        ],
      );
    }
    final l = context.l10n;
    final chatRef = ChatRef(
      accountId: call.account.id,
      conversationId: call.room,
    );
    final title =
        ref.watch(conversationProvider(chatRef.key))?.conversationName ??
        call.peer;
    final conference = call is Conference ? call as Conference : null;
    final streams = call is VideoCallStreams ? call as VideoCallStreams : null;
    final people = conference?.participants ?? const <CallParticipant>[];
    final grid =
        people.isNotEmpty &&
        (conference!.group || people.any((p) => p.video != null));
    final remoteStream = streams?.remoteVideoStream;
    final localStream = streams?.localVideoStream;
    final status = _statusText(context, call, l);
    final incoming = call.state == CallState.incoming;
    final hasVideoStage =
        grid ||
        remoteStream != null ||
        (localStream != null && call.cameraEnabled);
    final canVideoControls =
        (conference != null || call.video) &&
        (call.state == CallState.connected ||
            call.state == CallState.reconnecting ||
            call.cameraEnabled ||
            conference?.cameraEnabled == true);
    final videoEnabled = conference?.cameraEnabled ?? call.cameraEnabled;
    final showDevices =
        call.state == CallState.connected ||
        call.state == CallState.reconnecting;
    void reject() => unawaited(call.reject());
    void hangUp() => unawaited(call.hangUp());

    final content = Builder(
      builder: (context) {
        if (calls.minimized) {
          return _minimized(
            context,
            call: call,
            title: title,
            status: status,
            chat: chatRef,
            l: l,
            minimize: () {
              calls.minimized = false;
              calls.refresh();
            },
            end: hangUp,
            reject: reject,
          );
        }
        if (_near && !_speaker && !hasVideoStage && !incoming) {
          return AbsorbPointer(child: ColoredBox(color: baseScheme.surface));
        }
        final screen = _callContent(
          context,
          call: call,
          conference: conference,
          people: people,
          grid: grid,
          title: title,
          status: status,
          chat: chatRef,
          l: l,
          desktop: !mobile,
          incoming: incoming,
          canVideoControls: canVideoControls,
          videoEnabled: videoEnabled,
          showDevices: showDevices,
          remoteStream: remoteStream,
          localStream: localStream,
        );
        if (mobile) return screen;
        return ColoredBox(
          color: baseScheme.scrim.withValues(alpha: 0.62),
          child: screen,
        );
      },
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            ignoring: false,
            child: PageTransitionSwitcher(
              duration: motionDuration(context, kMotionBase),
              layoutBuilder: pageTransitionLayout(alignment: Alignment.center),
              transitionBuilder: transition,
              child: KeyedSubtree(
                key: ValueKey((call, calls.minimized, mobile)),
                child: content,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Monet tonal call backdrop. The active theme already carries the dynamic
/// wallpaper / platform accent palette; call surfaces stay flat instead of
/// layering a separate Telegram-style gradient.
class _CallBackground extends StatelessWidget {
  const _CallBackground({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(color: scheme.surfaceContainerLow, child: child);
  }
}

class _LocalVideo extends StatelessWidget {
  const _LocalVideo({
    required this.stream,
    required this.mirror,
    required this.desktop,
  });
  final rtc.MediaStream stream;
  final bool mirror;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 6,
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(AppDimens.cardRadius),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: desktop ? 156 : 104,
        height: desktop ? 108 : 148,
        child: _CallStreamView(stream: stream, mirror: mirror),
      ),
    );
  }
}

class _CallStreamView extends StatefulWidget {
  const _CallStreamView({required this.stream, this.mirror = false});
  final rtc.MediaStream stream;
  final bool mirror;

  @override
  State<_CallStreamView> createState() => _CallStreamViewState();
}

class _CallStreamViewState extends State<_CallStreamView> {
  final _renderer = rtc.RTCVideoRenderer();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await _renderer.initialize();
      if (!mounted) return;
      _renderer.srcObject = widget.stream;
      setState(() => _ready = true);
    } catch (_) {
      // Video stays blank while a platform renderer is unavailable.
    }
  }

  @override
  void didUpdateWidget(covariant _CallStreamView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready && oldWidget.stream != widget.stream) {
      _renderer.srcObject = widget.stream;
    }
  }

  @override
  void dispose() {
    if (_ready) _renderer.srcObject = null;
    unawaited(_renderer.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
      );
    }
    return rtc.RTCVideoView(
      _renderer,
      mirror: widget.mirror,
      objectFit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
    );
  }
}
