// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/media/crop_rotation_wheel.dart';
import 'package:resonchat/ui_features/chat/media/crop_selection.dart';
import 'package:resonchat/ui_features/chat/media/mobile_photo_crop.dart';
import 'package:resonchat/ui_features/chat/media/photo_transform.dart';

void main() {
  for (final (size, dark) in [
    (const Size(320, 580), false),
    (const Size(700, 320), true),
  ]) {
    testWidgets(
      'mobile crop tools use the active palette and preserve edits at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final theme = AppThemeTokens.fromSeed(
          Colors.green,
          dark ? Brightness.dark : Brightness.light,
        );
        final image = wallpaperPhoto(
          img.encodePng(img.Image(width: 300, height: 150)),
        );
        PhotoCropResult? result;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            locale: Locale(dark ? 'zh' : 'en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await Navigator.of(context).push(
                      MaterialPageRoute<PhotoCropResult>(
                        builder: (_) => MobilePhotoCrop(
                          image: image,
                          initial: const (
                            crop: CropSelection.full,
                            transform: PhotoTransform(),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        final open = find.text('Open');
        final context = tester.element(open);
        final l = context.l10n;
        await tester.runAsync(() => precacheImage(image, context));
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await tap(open);
        final wheel = find.byType(CropRotationWheel);
        final frame = find.byType(CropSelection);
        final mirror = find.byTooltip(l.photoMirror);
        final rotate = find.byTooltip(l.photoRotate);
        CropSelection selection() => tester.widget<CropSelection>(frame);
        CropRotationWheel dial() => tester.widget<CropRotationWheel>(wheel);
        expect(
          tester.getCenter(mirror).dx,
          lessThan(tester.getCenter(wheel).dx),
        );
        expect(
          tester.getCenter(rotate).dx,
          greaterThan(tester.getCenter(wheel).dx),
        );
        expect(
          dial().accent,
          dark ? theme.colorScheme.primary : theme.colorScheme.inversePrimary,
        );
        expect(find.text(l.reset), findsNothing);
        expect(find.text('0.0°'), findsOneWidget);
        final gesture = await tester.startGesture(tester.getCenter(wheel));
        await gesture.moveBy(const Offset(-80, 0));
        await tester.pump();
        expect(selection().rotating, isTrue);
        expect(dial().angle, inExclusiveRange(0, 45));
        await gesture.moveBy(const Offset(-300, 0));
        await tester.pump();
        expect(dial().angle, 45);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(selection().rotating, isFalse);
        await tap(mirror);
        expect(dial().angle, -45);
        for (final label in [l.cancel, l.reset, l.photoCrop]) {
          final button = find.widgetWithText(TextButton, label);
          expect(
            tester.getBottomLeft(button).dy,
            lessThanOrEqualTo(size.height - 12),
          );
        }
        await tap(rotate);
        expect(tester.getSize(frame).aspectRatio, closeTo(.5, .001));
        await tap(find.text(l.reset));
        expect(dial().angle, 0);
        expect(tester.getSize(frame).aspectRatio, closeTo(2, .001));
        await tester.longPress(mirror);
        await tester.pumpAndSettle();
        expect(find.text(l.photoAspectRatio), findsOneWidget);
        await tap(find.text('1:1'));
        expect(selection().lockAspect, isTrue);
        expect(selection().selection, const Rect.fromLTRB(.25, 0, .75, 1));
        await tap(mirror);
        await tap(rotate);
        await tester.drag(wheel, const Offset(64, 0));
        await tester.pumpAndSettle();
        final angle = dial().angle;
        expect(angle, inExclusiveRange(-45, 0));
        await tap(find.text(l.photoCrop));
        expect(result!.transform.mirrored, isTrue);
        expect(result!.transform.turns, 3);
        expect(result!.transform.angle, angle);
        expect(result!.crop, const Rect.fromLTRB(0, .25, 1, .75));
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
}
