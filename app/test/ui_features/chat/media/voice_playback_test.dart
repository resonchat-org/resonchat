// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/media/voice_message.dart';
import 'package:resonchat/ui_features/chat/media/voice_playback.dart';

class FakeVoiceBackend implements VoiceAudioBackend {
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _complete = StreamController<void>.broadcast();

  final List<String> calls = [];
  VoiceSource? lastSource;
  double speed = 1;
  int loadDelayMs = 0;

  @override
  Stream<Duration> get onPosition => _position.stream;
  @override
  Stream<Duration> get onDuration => _duration.stream;
  @override
  Stream<void> get onComplete => _complete.stream;

  void emitPosition(Duration d) => _position.add(d);
  void emitDuration(Duration d) => _duration.add(d);
  void emitComplete() => _complete.add(null);

  @override
  Future<void> play(VoiceSource source, {required double speed}) async {
    calls.add('play');
    lastSource = source;
    this.speed = speed;
    if (loadDelayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: loadDelayMs));
    }
  }

  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> resume() async => calls.add('resume');
  @override
  Future<void> seek(Duration position) async => calls.add('seek:$position');
  @override
  Future<void> setSpeed(double speed) async {
    calls.add('speed:$speed');
    this.speed = speed;
  }

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> dispose() async {
    await _position.close();
    await _duration.close();
    await _complete.close();
  }
}

ChatMessage voiceMessage({String id = 'voice-1'}) => ChatMessage(
  id: id,
  conversationId: 'a@b/c@d',
  sender: 'me',
  eventId: 'evt-$id',
  body: 'voice.m4a',
  timestamp: DateTime(2026, 1, 1),
  security: const MessageSecurity.plaintext(),
  incoming: false,
  sendStatus: 2,
  mediaMime: 'audio/mp4',
  mediaName: 'voice.m4a',
  localPath: 'mem://voice',
);

Widget wrap(Widget child, VoicePlaybackController controller) => ProviderScope(
  overrides: [
    voicePlaybackControllerProvider.overrideWith((ref) => controller),
  ],
  child: MaterialApp(
    theme: AppThemeTokens.light(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  test(
    'identical message IDs in different chats play distinct clips',
    () async {
      final backend = FakeVoiceBackend();
      final controller = VoicePlaybackController(backend: backend);
      addTearDown(controller.dispose);
      for (final key in ['one', 'two']) {
        await controller.toggle(
          id: '1',
          chatKey: key,
          title: key,
          loadSource: () async =>
              VoiceSource.bytes(Uint8List.fromList(key.codeUnits)),
        );
      }
      expect(controller.state.matches('one', '1'), isFalse);
      expect(controller.state.matches('two', '1'), isTrue);
      expect(backend.lastSource!.bytes, 'two'.codeUnits);
    },
  );

  test('waveform is deterministic, bounded and seed-dependent', () {
    final a = voiceWaveform('message-1');
    final b = voiceWaveform('message-1');
    final c = voiceWaveform('message-2');
    expect(a, b);
    expect(a, isNot(equals(c)));
    expect(a.length, 29);
    expect(a.every((v) => v >= 0.12 && v <= 1.0), isTrue);
    expect(a.toSet().length, greaterThan(5), reason: 'must not be flat');
  });

  test('duration and speed formatting', () {
    expect(formatVoiceDuration(Duration.zero), '0:00');
    expect(formatVoiceDuration(const Duration(seconds: 9)), '0:09');
    expect(formatVoiceDuration(const Duration(seconds: 125)), '2:05');
    expect(formatVoiceSpeed(1), '1x');
    expect(formatVoiceSpeed(1.5), '1.5x');
    expect(formatVoiceSpeed(2), '2x');
  });

  test(
    'controller plays, pauses, resumes and resumes without reload',
    () async {
      final backend = FakeVoiceBackend();
      final controller = VoicePlaybackController(backend: backend);
      var loads = 0;
      Future<VoiceSource> load() async {
        loads++;
        return VoiceSource.bytes(
          Uint8List.fromList([1, 2, 3]),
          mime: 'audio/mp4',
        );
      }

      await controller.toggle(
        id: 'm1',
        chatKey: 'chat',
        title: 'Voice message',
        loadSource: load,
      );
      expect(loads, 1);
      expect(controller.state.activeId, 'm1');
      expect(controller.state.playing, isTrue);
      expect(controller.state.loading, isFalse);
      expect(controller.state.title, 'Voice message');
      expect(backend.calls, contains('play'));
      expect(backend.lastSource?.bytes, isNotNull);

      await controller.toggle(
        id: 'm1',
        chatKey: 'chat',
        title: 'Voice message',
        loadSource: load,
      );
      expect(controller.state.playing, isFalse);
      expect(backend.calls.last, 'pause');
      expect(loads, 1);

      await controller.toggle(
        id: 'm1',
        chatKey: 'chat',
        title: 'Voice message',
        loadSource: load,
      );
      expect(controller.state.playing, isTrue);
      expect(backend.calls.last, 'resume');
      expect(loads, 1);

      await controller.close();
      expect(controller.state.active, isFalse);
      expect(backend.calls.last, 'stop');
      controller.dispose();
    },
  );

  test(
    'switching clips stops the previous one and reports position/duration',
    () async {
      final backend = FakeVoiceBackend();
      final controller = VoicePlaybackController(backend: backend);
      final source = VoiceSource.bytes(Uint8List.fromList([1]));

      await controller.toggle(
        id: 'a',
        chatKey: 'chat',
        title: 'A',
        loadSource: () async => source,
      );
      backend.calls.clear();
      await controller.toggle(
        id: 'b',
        chatKey: 'chat',
        title: 'B',
        loadSource: () async => source,
      );
      expect(backend.calls.first, 'stop');
      expect(controller.state.activeId, 'b');

      backend.emitDuration(const Duration(seconds: 10));
      backend.emitPosition(const Duration(seconds: 4));
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.duration, const Duration(seconds: 10));
      expect(controller.state.progress, closeTo(0.4, 0.001));

      await controller.seek(const Duration(seconds: 20));
      expect(controller.state.position, const Duration(seconds: 10));
      await controller.seek(const Duration(seconds: -5));
      expect(controller.state.position, Duration.zero);

      await controller.cycleSpeed();
      expect(controller.state.speed, 1.5);
      expect(backend.calls, contains('speed:1.5'));
      await controller.cycleSpeed();
      await controller.cycleSpeed();
      expect(controller.state.speed, 1.0);

      backend.emitComplete();
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.playing, isFalse);
      expect(controller.state.position, Duration.zero);
      controller.dispose();
    },
  );

  test('closing while the source is loading prevents late playback', () async {
    final backend = FakeVoiceBackend();
    final controller = VoicePlaybackController(backend: backend);
    addTearDown(controller.dispose);
    final started = Completer<void>();
    final source = Completer<VoiceSource>();
    final pending = controller.toggle(
      id: '1',
      chatKey: 'chat',
      title: 'test',
      loadSource: () {
        started.complete();
        return source.future;
      },
    );
    await started.future;
    await controller.close();
    source.complete(VoiceSource.bytes(Uint8List(1)));
    await pending;
    expect(backend.calls, isNot(contains('play')));
    expect(controller.state.active, isFalse);
  });

  test('a load failure clears the active clip and keeps the error', () async {
    final backend = FakeVoiceBackend();
    final controller = VoicePlaybackController(backend: backend);
    await controller.toggle(
      id: 'bad',
      chatKey: 'chat',
      title: 'Bad',
      loadSource: () async => throw StateError('missing file'),
    );
    expect(controller.state.active, isFalse);
    expect(controller.state.error, contains('missing file'));
    controller.dispose();
  });

  testWidgets(
    'a narrow voice bubble measures and seeks at its rendered width',
    (tester) async {
      final backend = FakeVoiceBackend();
      final controller = VoicePlaybackController(backend: backend);
      await tester.pumpWidget(
        wrap(
          SizedBox(
            width: 200,
            child: IntrinsicHeight(
              child: IntrinsicWidth(
                child: VoiceMessageTile(
                  message: voiceMessage(),
                  chatKey: 'chat',
                  sourceLoader: () async =>
                      VoiceSource.bytes(Uint8List.fromList([1])),
                ),
              ),
            ),
          ),
          controller,
        ),
      );
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pumpAndSettle();
      backend.emitDuration(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      final waveform = find.descendant(
        of: find.byType(VoiceMessageTile),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is GestureDetector &&
              widget.onHorizontalDragUpdate != null,
        ),
      );
      final bounds = tester.getRect(waveform);
      await tester.tapAt(bounds.center);
      await tester.pump();
      expect(controller.state.position, const Duration(seconds: 5));
      await tester.dragFrom(bounds.center, Offset(bounds.width / 2, 0));
      await tester.pumpAndSettle();
      expect(controller.state.position, const Duration(seconds: 10));
    },
  );

  testWidgets('voice tile plays, cycles speed and mini player closes', (
    tester,
  ) async {
    final backend = FakeVoiceBackend();
    final controller = VoicePlaybackController(backend: backend);
    await tester.pumpWidget(
      wrap(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            VoiceMessageTile(
              message: voiceMessage(),
              chatKey: 'chat',
              sourceLoader: () async =>
                  VoiceSource.bytes(Uint8List.fromList([1, 2, 3])),
            ),
            const VoiceMiniPlayer(),
          ],
        ),
        controller,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Voice message'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.text('1x'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(backend.calls, contains('play'));
    expect(find.byIcon(Icons.pause_rounded), findsNWidgets(2));

    await tester.tap(find.text('1x').first);
    await tester.pump();
    expect(find.text('1.5x'), findsWidgets);

    await tester.tap(find.text('1.5x').first);
    await tester.pump();
    expect(controller.state.speed, 2.0);

    // Close from the mini player stops and removes it.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(controller.state.active, isFalse);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
  });
}
