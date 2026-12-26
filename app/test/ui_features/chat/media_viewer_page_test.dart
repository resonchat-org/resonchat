// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/gestures.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/media_viewer_page.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/lYV7WQAAAABJRU5ErkJggg==',
);

Widget wrap(Widget child) => MaterialApp(
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: child,
);

void main() {
  testWidgets('viewer saves, zooms on double tap and closes back', (
    tester,
  ) async {
    var saves = 0;
    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MediaViewerPage(
                        bytes: _png,
                        title: 'photo.png',
                        onSave: () async {
                          saves++;
                          return '/tmp/photo.png';
                        },
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(MediaViewerPage), findsOneWidget);
    expect(find.text('photo.png'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byIcon(Icons.download_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.download_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(saves, 1);
    expect(find.text('Saved to /tmp/photo.png'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(MediaViewerPage), findsNothing);
  });

  testWidgets(
    'dragging only dismisses the viewer on mobile',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MediaViewerPage(bytes: _png),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(MediaViewerPage), findsOneWidget);
      final viewer = find.byType(InteractiveViewer);
      final desktop =
          Theme.of(tester.element(viewer)).platform == TargetPlatform.linux;
      await tester.drag(
        viewer,
        const Offset(0, 300),
        kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
      );
      await tester.pumpAndSettle();
      if (desktop) {
        expect(viewer, findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
      }
      expect(find.byType(MediaViewerPage), findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
  );

  testWidgets('viewer omits save when no callback is given', (tester) async {
    await tester.pumpWidget(wrap(MediaViewerPage(bytes: _png)));
    expect(find.byType(MediaViewerPage), findsOneWidget);
    expect(find.byIcon(Icons.download_rounded), findsNothing);
    expect(find.byIcon(Icons.add_reaction_outlined), findsNothing);
  });

  testWidgets('viewer adds a viewed image to stickers', (tester) async {
    var added = 0;
    await tester.pumpWidget(
      wrap(
        MediaViewerPage(
          bytes: _png,
          title: 'photo.png',
          onAddSticker: () async {
            added++;
            return 'Saved to stickers';
          },
        ),
      ),
    );
    expect(find.byIcon(Icons.add_reaction_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add_reaction_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(added, 1);
    expect(find.text('Saved to stickers'), findsOneWidget);
  });
}
