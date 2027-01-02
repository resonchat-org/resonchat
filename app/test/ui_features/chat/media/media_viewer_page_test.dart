// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/image.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/blog/xmpp/blog_media.dart';
import 'package:resonchat/ui_features/chat/media/media_viewer_page.dart';

final _png = img.encodePng(img.Image(width: 120, height: 80));

Widget wrap(Widget child) => MaterialApp(
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: child,
);

void main() {
  for (final mode in ['mobile', 'desktop', 'blog']) {
    testWidgets('$mode viewer dismisses only on the backdrop', (tester) async {
      final desktop = mode == 'desktop';
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = desktop
          ? const Size(1280, 900)
          : const Size(390, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrap(
          DesktopWindows(
            child: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () {
                    Widget viewer(BuildContext _) =>
                        MediaViewerPage(bytes: _png, heroTag: 'photo');
                    if (desktop) {
                      DesktopWindows.maybeOf(context)!
                          .showTask(DesktopTask.viewer, viewer);
                    } else if (mode == 'blog') {
                      showBlogImageViewer(context, _png);
                    } else {
                      Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: viewer));
                    }
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => precacheImage(
          DisplayImage(_png, const Size.square(160)),
          tester.element(find.text('open')),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final viewer = find.byType(InteractiveViewer);
      final kind = desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch;
      await tester.tap(viewer, kind: kind);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(viewer, findsOneWidget);
      await tester.tapAt(
        tester.getRect(viewer).centerLeft + const Offset(20, 0),
        kind: kind,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);

      if (desktop) {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(viewer, findsOneWidget);
        await tester.tapAt(const Offset(10, 450), kind: kind);
        await tester.pumpAndSettle();
        expect(viewer, findsNothing);
      }
    });
  }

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

    final viewer = find.byType(InteractiveViewer);
    await tester.tap(viewer);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(viewer);
    await tester.pumpAndSettle();
    final transform = tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!;
    expect(transform.value.getMaxScaleOnAxis(), greaterThan(1));

    await tester.tap(find.byIcon(Icons.download_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    final l10n = tester.element(viewer).l10n;
    expect(saves, 1);
    expect(
      find.text(
        kIsWeb ? l10n.downloadStarted : l10n.savedToPath('/tmp/photo.png'),
      ),
      findsOneWidget,
    );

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

  testWidgets('viewer top bar stays readable over a bright image', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.reset);
    final white = img.encodePng(
      img.Image(width: 390, height: 800, numChannels: 3)
        ..clear(img.ColorRgb8(255, 255, 255)),
    );
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: wrap(
          MediaViewerPage(
            bytes: white,
            title: 'photo.png',
            onSave: () async => '/tmp/photo.png',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => precacheImage(
        DisplayImage(white, const Size(390, 800), viewer: true),
        tester.element(find.byType(MediaViewerPage)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(appBar.iconTheme?.color, Colors.white);
    expect(appBar.actionsIconTheme?.color, Colors.white);
    final action = find.byIcon(Icons.download_rounded);
    expect(IconTheme.of(tester.element(action)).color, Colors.white);
    await tester.runAsync(() async {
      final box =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage();
      final bytes = (await image.toByteData())!;
      image.dispose();
      Color pixel(int x, int y) {
        final i = 4 * (y * 390 + x);
        return Color.fromARGB(
          bytes.getUint8(i + 3),
          bytes.getUint8(i),
          bytes.getUint8(i + 1),
          bytes.getUint8(i + 2),
        );
      }

      // The white photo fills the screen, including behind the app bar.
      expect(pixel(195, 400), const Color(0xFFFFFFFF));
      final top = pixel(195, 10).computeLuminance();
      final contrast = (1.0 + 0.05) / (top + 0.05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    });
  });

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
