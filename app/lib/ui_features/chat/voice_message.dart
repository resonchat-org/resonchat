// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// In-bubble voice message player and the global mini player. Layout and
// gestures follow Telegram's voice bubbles: play disc, waveform scrubber,
// elapsed/total duration, and a tap-to-cycle speed chip.

import 'dart:async';
import 'dart:math' as math;

import 'package:animations/animations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/audio_duration.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/voice_playback.dart';

String formatVoiceSpeed(double speed) {
  if (speed == speed.roundToDouble()) return '${speed.round()}x';
  return '${speed.toStringAsFixed(1)}x';
}

/// Voice / audio attachment rendered as a player instead of a file row.
class VoiceMessageTile extends ConsumerStatefulWidget {
  const VoiceMessageTile({
    super.key,
    required this.message,
    required this.chatKey,
    this.sourceLoader,
  });

  final ChatMessage message;
  final String chatKey;

  /// Tests inject raw bytes here; production reads [mediaStore].
  final Future<VoiceSource> Function()? sourceLoader;

  @override
  ConsumerState<VoiceMessageTile> createState() => _VoiceMessageTileState();
}

class _VoiceMessageTileState extends ConsumerState<VoiceMessageTile> {
  Duration? _localDuration;
  int _generation = 0;

  ChatMessage get message => widget.message;
  String get chatKey => widget.chatKey;
  Future<VoiceSource> Function()? get sourceLoader => widget.sourceLoader;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLocalDuration());
  }

  @override
  void didUpdateWidget(covariant VoiceMessageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatKey != chatKey ||
        oldWidget.message.id != message.id ||
        oldWidget.message.mediaMime != message.mediaMime ||
        oldWidget.message.localPath != message.localPath) {
      _generation++;
      _localDuration = null;
      unawaited(_loadLocalDuration());
    }
  }

  Future<void> _loadLocalDuration() async {
    final generation = _generation;
    final path = message.localPath;
    if (!mediaStore.existsSync(path)) return;
    final bytes = await mediaStore.readBytes(path);
    if (bytes == null || !mounted || generation != _generation) return;
    final duration = parseAudioDuration(bytes, mime: message.mediaMime);
    if (duration != null && mounted) {
      setState(() => _localDuration = duration);
    }
  }

  static Future<VoiceSource> _defaultSource(ChatMessage message) async {
    final bytes = await mediaStore.readBytes(message.localPath);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('voice file unavailable');
    }
    return VoiceSource.bytes(bytes, mime: message.mediaMime);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final tg = context.appColors;
    final waveform = voiceWaveform('${message.id}:${message.eventId}');
    final controller = ref.read(voicePlaybackControllerProvider);

    return Consumer(
      builder: (context, ref, _) {
        final state = ref.watch(voicePlaybackControllerProvider).state;
        final active = state.matches(chatKey, message.id);
        final playing = active && state.playing;
        final loading = active && state.loading;
        final duration = active ? state.duration : Duration.zero;
        final knownDuration = duration > Duration.zero
            ? duration
            : _localDuration;
        final position = active ? state.position : Duration.zero;
        final progress = active ? state.progress : 0.0;
        final error = active ? state.error : null;

        Future<void> toggle() async {
          final clip = message;
          final loader = sourceLoader;
          final generation = _generation;
          await controller.toggle(
            id: message.id,
            chatKey: chatKey,
            title: l10n.voiceMessage,
            loadSource: () async {
              final source = await (loader?.call() ?? _defaultSource(clip));
              if (mounted &&
                  generation == _generation &&
                  _localDuration == null) {
                final parsed = parseAudioDuration(
                  source.bytes,
                  mime: source.mime,
                );
                if (parsed != null && mounted) {
                  setState(() => _localDuration = parsed);
                }
              }
              return source;
            },
          );
        }

        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 252),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PlayDisc(
                  playing: playing,
                  loading: loading,
                  color: colors.primary,
                  onColor: colors.onPrimary,
                  tooltip: playing ? l10n.voicePause : l10n.voicePlay,
                  onTap: toggle,
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 188,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Waveform(
                        bars: waveform,
                        progress: progress,
                        playedColor: colors.primary,
                        idleColor: colors.onSurfaceVariant.withValues(
                          alpha: 0.42,
                        ),
                        onSeek: active && duration > Duration.zero
                            ? (fraction) => unawaited(
                                controller.seek(
                                  Duration(
                                    milliseconds:
                                        (duration.inMilliseconds * fraction)
                                            .round(),
                                  ),
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              active && duration > Duration.zero
                                  ? '${formatVoiceDuration(position)} / ${formatVoiceDuration(duration)}'
                                  : (knownDuration != null
                                        ? formatVoiceDuration(knownDuration)
                                        : l10n.voiceMessage),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: error != null
                                        ? colors.error
                                        : tg.textSecondary,
                                  ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          _SpeedChip(
                            speed: state.speed,
                            onTap: () => unawaited(controller.cycleSpeed()),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PlayDisc extends StatelessWidget {
  const _PlayDisc({
    required this.playing,
    required this.loading,
    required this.color,
    required this.onColor,
    required this.tooltip,
    required this.onTap,
  });

  final bool playing;
  final bool loading;
  final Color color;
  final Color onColor;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: color,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: loading ? null : onTap,
            child: SizedBox(
              width: 36,
              height: 36,
              child: Center(
                child: PageTransitionSwitcher(
                  duration: reduceMotion ? Duration.zero : kMotionFast,
                  layoutBuilder: pageTransitionLayout(
                    alignment: Alignment.center,
                  ),
                  transitionBuilder: (child, primary, secondary) =>
                      FadeThroughTransition(
                        animation: primary,
                        secondaryAnimation: secondary,
                        fillColor: Colors.transparent,
                        child: child,
                      ),
                  child: loading
                      ? SizedBox(
                          key: const ValueKey('loading'),
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: onColor,
                          ),
                        )
                      : Icon(
                          playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          key: ValueKey(playing ? 'pause' : 'play'),
                          color: onColor,
                          size: 24,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeedChip extends StatelessWidget {
  const _SpeedChip({required this.speed, required this.onTap});

  final double speed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: context.l10n.voiceSpeed,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            formatVoiceSpeed(speed),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _Waveform extends StatelessWidget {
  const _Waveform({
    required this.bars,
    required this.progress,
    required this.playedColor,
    required this.idleColor,
    this.onSeek,
  });

  final List<double> bars;
  final double progress;
  final Color playedColor;
  final Color idleColor;
  final ValueChanged<double>? onSeek;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        void seekAt(Offset local) {
          final cb = onSeek;
          if (cb == null || width <= 0) return;
          cb((local.dx / width).clamp(0.0, 1.0));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => seekAt(d.localPosition),
          onHorizontalDragUpdate: (d) => seekAt(d.localPosition),
          child: CustomPaint(
            size: Size(width, 30),
            painter: _WaveformPainter(
              bars: bars,
              progress: progress,
              played: playedColor,
              idle: idleColor,
            ),
          ),
        );
      },
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({
    required this.bars,
    required this.progress,
    required this.played,
    required this.idle,
  });

  final List<double> bars;
  final double progress;
  final Color played;
  final Color idle;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || size.width <= 0) return;
    final slot = size.width / bars.length;
    final barWidth = math.max(2.0, slot * 0.48);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = barWidth;
    final centerY = size.height / 2;
    final maxHalf = size.height / 2 - 1;
    final playedUntil = size.width * progress.clamp(0.0, 1.0);
    for (var i = 0; i < bars.length; i++) {
      final x = slot * i + slot / 2;
      final half = math.max(2.0, maxHalf * bars[i]);
      paint.color = x <= playedUntil ? played : idle;
      canvas.drawLine(
        Offset(x, centerY - half),
        Offset(x, centerY + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter old) =>
      old.progress != progress ||
      old.played != played ||
      old.idle != idle ||
      !identical(old.bars, bars);
}

/// Floating mini player above the composer. Shown while any voice clip is
/// loaded, so playback stays controllable after scrolling away or switching
/// chats.
class VoiceMiniPlayer extends ConsumerWidget {
  const VoiceMiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(voicePlaybackControllerProvider);
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Consumer(
      builder: (context, ref, _) {
        final state = ref.watch(voicePlaybackControllerProvider).state;
        final active = state.active;
        return MotionCollapse(
          visible: active,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 4),
            child: Material(
              color: scheme.surfaceContainerHigh,
              elevation: 1,
              borderRadius: BorderRadius.circular(AppDimens.cardRadius),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(
                    value: state.duration > Duration.zero
                        ? state.progress
                        : null,
                    minHeight: 2,
                    color: scheme.primary,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                    child: Row(
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          color: scheme.primary,
                          size: 22,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                state.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurface,
                                    ),
                              ),
                              Text(
                                state.duration > Duration.zero
                                    ? '${formatVoiceDuration(state.position)} / ${formatVoiceDuration(state.duration)}'
                                    : formatVoiceSpeed(state.speed),
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        _SpeedChip(
                          speed: state.speed,
                          onTap: () => unawaited(controller.cycleSpeed()),
                        ),
                        IconButton(
                          tooltip: state.playing
                              ? context.l10n.voicePause
                              : context.l10n.voicePlay,
                          onPressed: state.loading
                              ? null
                              : () {
                                  final id = state.activeId;
                                  if (id == null) return;
                                  unawaited(
                                    controller.toggle(
                                      id: id,
                                      chatKey: state.chatKey,
                                      title: state.title,
                                      // Same-id toggle pauses/resumes without
                                      // reloading the source.
                                      loadSource: () =>
                                          Future<VoiceSource>.error(
                                            StateError('inactive'),
                                          ),
                                    ),
                                  );
                                },
                          icon: PageTransitionSwitcher(
                            duration: reduceMotion
                                ? Duration.zero
                                : kMotionFast,
                            layoutBuilder: pageTransitionLayout(
                              alignment: Alignment.center,
                            ),
                            transitionBuilder: (child, primary, secondary) =>
                                FadeThroughTransition(
                                  animation: primary,
                                  secondaryAnimation: secondary,
                                  fillColor: Colors.transparent,
                                  child: child,
                                ),
                            child: Icon(
                              state.playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              key: ValueKey(state.playing ? 'pause' : 'play'),
                              color: scheme.primary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: context.l10n.voiceClose,
                          onPressed: () => unawaited(controller.close()),
                          icon: Icon(
                            Icons.close_rounded,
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
        );
      },
    );
  }
}
