// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/webrtc/media.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/calls/call_settings.dart';
import 'package:resonchat/ui_features/calls/call_ui.dart';

import '../../domain/calls/call_fixture.dart';

class _VideoCall extends TestCall {
  _VideoCall(super.accountId) {
    video = true;
  }
  bool _camera = true;
  int flips = 0;
  @override
  bool get cameraEnabled => _camera;
  @override
  Future<void> setCamera(bool enabled) async {
    _camera = enabled;
  }

  @override
  Future<void> flipCamera() async {
    flips++;
  }
}

void main() {
  tearDown(() => calls.configure(false, false));
  testWidgets(
    'call controls above the navigator minimize, restore and hang up',
    (tester) async {
      calls.configure(true, false);
      final call = TestCall('a');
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
      await tester.pumpAndSettle();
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
      await tester.pumpAndSettle();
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

  testWidgets(
    'incoming call answers or declines from the Nagram-style screen',
    (tester) async {
      calls.configure(true, false);
      final call = TestCall('a');
      calls.claim(call);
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
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Incoming voice call'), findsOneWidget);
      expect(find.byTooltip('Answer'), findsOneWidget);
      expect(find.byTooltip('Decline'), findsOneWidget);
      await tester.tap(find.byTooltip('Decline'));
      await tester.pumpAndSettle();
      expect(call.reason, CallEndReason.rejected);
      expect(calls.current, isNull);
    },
  );

  testWidgets('video call exposes camera and flip controls', (tester) async {
    calls.configure(true, false);
    final call = _VideoCall('a');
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
          home: const Scaffold(body: SizedBox.shrink()),
        ),
      ),
    );
    await tester.pump();
    expect(find.byTooltip('Turn off camera'), findsOneWidget);
    await tester.tap(find.byTooltip('Switch camera'));
    await tester.pump();
    expect(call.flips, 1);
    await tester.tap(find.byTooltip('Turn off camera'));
    await tester.pump();
    expect(call.cameraEnabled, isFalse);
    expect(find.byTooltip('Turn on camera'), findsOneWidget);
    await tester.tap(find.byTooltip('Turn on camera'));
    await tester.pump();
    expect(call.cameraEnabled, isTrue);
    await tester.tap(find.byIcon(Icons.call_end));
    await tester.pumpAndSettle();
    expect(calls.current, isNull);
  });

  testWidgets('desktop call uses a Telegram-style floating panel', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    calls.configure(true, false);
    final call = TestCall('a');
    calls.claim(call);
    call.update(CallState.connected);
    final theme = AppThemeTokens.light();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountSessionProvider.overrideWith((ref, id) => null),
          conversationProvider.overrideWith((ref, key) => null),
        ],
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, child) =>
              ShellOverlay(child: CallLayer(child: child!)),
          home: const Scaffold(body: SizedBox.shrink()),
        ),
      ),
    );
    await tester.pump();
    expect(find.byTooltip('Minimize call'), findsOneWidget);
    expect(find.byTooltip('Mute microphone'), findsOneWidget);
    expect(find.byTooltip('Hang up'), findsOneWidget);
    expect(find.byTooltip('Audio devices'), findsOneWidget);
    final panel = find.byWidgetPredicate(
      (widget) => widget is Material && widget.elevation == 14,
    );
    expect(panel, findsOneWidget);
    expect(
      tester.widget<Material>(panel).color,
      theme.colorScheme.surfaceContainerLow,
    );
    final size = tester.getSize(panel);
    expect(size.width, lessThanOrEqualTo(720));
    expect(size.height, lessThanOrEqualTo(540));
    await tester.tap(find.byTooltip('Hang up'));
    await tester.pumpAndSettle();
    expect(calls.current, isNull);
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
