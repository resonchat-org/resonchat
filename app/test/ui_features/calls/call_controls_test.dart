// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/webrtc/media.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/calls/call_settings.dart';
import 'package:resonchat/ui_features/calls/call_ui.dart';

import '../../domain/call_fixture.dart';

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
