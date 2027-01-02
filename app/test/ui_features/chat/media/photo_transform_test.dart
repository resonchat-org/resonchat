// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/appearance/chat_wallpaper.dart';
import 'package:resonchat/ui_features/chat/media/crop_rotation_wheel.dart';
import 'package:resonchat/ui_features/chat/media/crop_selection.dart';
import 'package:resonchat/ui_features/chat/media/mobile_photo_crop.dart';
import 'package:resonchat/ui_features/chat/media/photo_transform.dart';
import 'package:resonchat/ui_features/settings/wallpaper_viewport.dart';

final _android = TargetPlatformVariant.only(TargetPlatform.android);
const _canvas = Rect.fromLTWH(16, 16, 320, 320);
const _square = Rect.fromLTWH(48, 48, 256, 256);
const _offCenter = Rect.fromLTRB(.15, .2, .55, .8);

void main() {
  testWidgets('crop gestures and wallpaper agree on source coordinates', (
    tester,
  ) async {
    final photo = _Photo(tester);
    await photo.open(_offCenter);
    final l = photo.l;
    final tap = photo.tap;
    Future<Offset> sample([double dx = 0, double dy = 0]) async {
      final pixels = await photo.snapshot();
      return pixels(_square.center.translate(dx, dy));
    }

    final anchor = await sample();
    expect(anchor, within(distance: 2, from: const Offset(84, 80)));
    final wheel = find.byType(CropRotationWheel);
    await tester.drag(wheel, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(
      await sample(),
      within(distance: 2, from: anchor),
      reason: 'straighten about the selection, not the original image',
    );
    expect(
      (await sample(72)).dy,
      lessThan(anchor.dy),
      reason: 'left swipe rotates clockwise',
    );
    final beforeFlip = await sample(65, -20);
    await tap(find.byTooltip(l.photoMirror));
    expect(await sample(-65, -20), within(distance: 2, from: beforeFlip));
    final beforeTurn = await sample(70, 20);
    await tap(find.byTooltip(l.photoRotate));
    expect(await sample(20, -70), within(distance: 2, from: beforeTurn));
    final beforePan = await sample();
    await tester.dragFrom(const Offset(176, 176), const Offset(42, 26));
    await tester.pumpAndSettle();
    expect(
      await sample(42, 26),
      within(distance: 2, from: beforePan),
      reason: 'the image follows the finger on screen',
    );
    final center = await sample();
    final detail = await sample(72, 37);
    await tap(find.text(l.photoCrop));
    await photo.apply();
    expect(await sample(), within(distance: 2, from: center));
    expect(await sample(72, 37), within(distance: 2, from: detail));
  }, variant: _android);

  testWidgets('straightened corner crop keeps the framed pixels on release', (
    tester,
  ) async {
    final photo = _Photo(tester);
    await photo.open(CropSelection.full, size: const Size(320, 580));
    await photo.tap(find.byTooltip(photo.l.photoRotate));
    await tester.drag(find.byType(CropRotationWheel), const Offset(-48, 0));
    await tester.pumpAndSettle();
    final before = photo.frame;
    const delta = Offset(60, 30);
    final selected = Rect.fromPoints(
      before.topLeft + delta,
      before.bottomRight,
    );
    final pixels = await photo.region(selected);
    final drag = await tester.startGesture(before.topLeft + const Offset(2, 2));
    await drag.moveBy(delta);
    await tester.pump();
    expect(photo.frame, rectMoreOrLessEquals(selected));
    _samePixels(await photo.region(), pixels);
    await drag.up();
    await tester.pump();
    expect(photo.frame, rectMoreOrLessEquals(selected));
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      photo.frame.center.dx,
      inExclusiveRange(before.center.dx, selected.center.dx),
    );
    expect(photo.frame.width, greaterThan(selected.width));
    _samePixels(await photo.region(), pixels);
    await tester.pumpAndSettle();
    expect(photo.frame.center, within(distance: .01, from: before.center));
    _samePixels(await photo.region(), pixels);
    final settled = photo.frame;
    await photo.tap(find.text(photo.l.photoCrop));
    await photo.apply(settled);
    _samePixels(await photo.region(settled), pixels);
  }, variant: _android);

  testWidgets('mirror twice and four left turns restore a straightened crop', (
    tester,
  ) async {
    final photo = _Photo(tester);
    await photo.open(const Rect.fromLTRB(.04, .1, .62, .55));
    await tester.drag(find.byType(CropRotationWheel), const Offset(-110, 0));
    await tester.pumpAndSettle();
    final original = await photo.region();
    for (var i = 0; i < 2; i++) {
      await photo.tap(find.byTooltip(photo.l.photoMirror));
    }
    _samePixels(await photo.region(), original);
    for (var i = 0; i < 4; i++) {
      await photo.tap(find.byTooltip(photo.l.photoRotate));
    }
    _samePixels(await photo.region(), original);
  }, variant: _android);

  testWidgets(
    'straightening an edge selection covers the corners without moving the pivot',
    (tester) async {
      final photo = _Photo(tester);
      await photo.open(const Rect.fromLTRB(0, 0, .4, .6));
      final original = await photo.region();
      final wheel = find.byType(CropRotationWheel);
      final drag = await tester.startGesture(tester.getCenter(wheel));
      for (final dx in [-40.0, -80.0, -140.0]) {
        await drag.moveBy(Offset(dx, 0));
        await tester.pump();
        final current = await photo.region(photo.frame.deflate(3), 0);
        expect(current[4], within(distance: 2, from: original[4]));
      }
      await drag.moveBy(const Offset(300, 0));
      await drag.up();
      await tester.pumpAndSettle();
      final tilted = await photo.region();
      await photo.tap(find.text(photo.l.photoCrop));
      await photo.apply();
      _samePixels(await photo.region(_square), tilted);
      await photo.region(_square.deflate(2), 0);
    },
    variant: _android,
  );

  testWidgets('a second drag can take over a moving frame', (tester) async {
    final photo = _Photo(tester);
    await photo.open(_offCenter);
    await tester.dragFrom(
      photo.frame.topLeft + const Offset(2, 2),
      const Offset(80, 40),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final moving = photo.frame;
    final drag = await tester.startGesture(
      moving.bottomRight - const Offset(2, 2),
    );
    await tester.pump(const Duration(milliseconds: 90));
    expect(photo.frame, rectMoreOrLessEquals(moving));
    const delta = Offset(-28, -45);
    await drag.moveBy(delta);
    await tester.pump();
    expect(
      photo.frame,
      rectMoreOrLessEquals(
        Rect.fromPoints(moving.topLeft, moving.bottomRight + delta),
      ),
    );
    final pixels = await photo.region();
    await drag.up();
    await tester.pumpAndSettle();
    expect(photo.frame.center, within(distance: .01, from: _square.center));
    _samePixels(await photo.region(), pixels);
  }, variant: _android);

  testWidgets('reduced motion centers the released frame immediately', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final photo = _Photo(tester);
    await photo.open(_offCenter);
    await tester.dragFrom(
      photo.frame.topLeft + const Offset(2, 2),
      const Offset(60, 30),
    );
    await tester.pump();
    expect(photo.frame.center, within(distance: .01, from: _square.center));
    expect(photo.frame.width, lessThan(_square.width));
  }, variant: _android);

  testWidgets('holding a handle inside the screen expands the photo area', (
    tester,
  ) async {
    final photo = _Photo(tester);
    await photo.open(_offCenter, transform: const PhotoTransform(angle: 15));
    final bounds = photo.frame;
    expect(bounds, rectMoreOrLessEquals(_square));
    final initial = await photo.region();
    final edge = bounds.centerRight;
    final drag = await tester.startGesture(edge - const Offset(4, 0));
    // Use the reserved margin first, without auto-scrolling.
    await drag.moveBy(const Offset(20, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(photo.frame.right, closeTo(bounds.right + 20, .01));
    expect(photo.frame.left, closeTo(bounds.left, .01));
    // Even after the outward nudge, there are twelve logical pixels of
    // screen to spare. Holding still should keep revealing more photo.
    await drag.moveBy(const Offset(20, 0));
    await tester.pump();
    final first = photo.selection.width;
    await tester.pump(const Duration(milliseconds: 180));
    expect(photo.selection.width, greaterThan(first));
    expect(photo.frame.right, lessThanOrEqualTo(_canvas.right + .01));
    final expanded = await photo.region();
    expect(
      (expanded[5] - expanded[3]).distance,
      greaterThan((initial[5] - initial[3]).distance),
    );
    await drag.moveBy(const Offset(-30, 0));
    await tester.pump();
    final reversed = photo.frame;
    expect(reversed.right, closeTo(_canvas.right - 30, .01));
    final pixels = await photo.region();
    await tester.pump(const Duration(milliseconds: 200));
    expect(photo.frame, rectMoreOrLessEquals(reversed));
    await drag.up();
    await tester.pumpAndSettle();
    expect(photo.frame.right, closeTo(bounds.right, .01));
    _samePixels(await photo.region(), pixels);
  }, variant: _android);

  testWidgets(
    'outward corner drag stops at the image and respects a locked ratio',
    (tester) async {
      final photo = _Photo(tester);
      await photo.open(CropSelection.full, size: const Size(352, 640));
      await tester.longPress(find.byTooltip(photo.l.photoMirror));
      await tester.pumpAndSettle();
      await photo.tap(find.text('1:1'));
      await tester.dragFrom(
        photo.frame.bottomRight - const Offset(2, 2),
        const Offset(-120, -120),
      );
      await tester.pumpAndSettle();
      final before = photo.frame;
      final width = photo.selection.width;
      final drag = await tester.startGesture(
        before.bottomRight - const Offset(5, 5),
      );
      await drag.moveBy(const Offset(40, 40));
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 80));
        expect(photo.frame.width, closeTo(photo.frame.height, .01));
        expect(photo.frame.right, lessThanOrEqualTo(_canvas.right + .01));
      }
      expect(photo.selection.width, greaterThan(width));
      expect(photo.selection.height, closeTo(1, 1e-9));
      expect(tester.binding.hasScheduledFrame, isFalse);
      final area = await photo.region();
      await drag.up();
      await tester.pumpAndSettle();
      _samePixels(await photo.region(), area);
    },
    variant: _android,
  );

  testWidgets('stretching a tilted frame cannot uncover a corner', (
    tester,
  ) async {
    final photo = _Photo(tester);
    await photo.open(
      const Rect.fromLTRB(.2, .22, .8, .52),
      transform: const PhotoTransform(angle: 35),
    );
    final before = photo.frame;
    final drag = await tester.startGesture(before.topCenter);
    await drag.moveBy(const Offset(0, -60));
    await tester.pump();
    expect(photo.frame.height, greaterThan(before.height));
    await photo.region(photo.frame.deflate(4), 0);
    final pixels = await photo.region();
    await drag.up();
    await tester.pumpAndSettle();
    _samePixels(await photo.region(), pixels);
  }, variant: _android);

  testWidgets(
    'preview panning starts at the visible part of a tilted free crop',
    (tester) async {
      final photo = _Photo(tester);
      await photo.preview(CropSelection.full, const PhotoTransform(angle: 25));
      final before = await photo.region(_square);
      const delta = Offset(35, 20);
      await tester.dragFrom(_square.center, delta);
      await tester.pumpAndSettle();
      expect(
        (await photo.snapshot())(_square.center + delta),
        within(distance: 2, from: before[4]),
      );
      await tester.dragFrom(_square.center + delta, -delta);
      await tester.pumpAndSettle();
      _samePixels(await photo.region(_square), before);
    },
    variant: _android,
  );

  for (final editor in ['preview', 'crop']) {
    const transform = PhotoTransform(angle: -23, mirrored: true, turns: 3);
    const crop = Rect.fromLTRB(.2, .3, .8, .7);
    Future<_Photo> setup(WidgetTester tester) async {
      final photo = _Photo(tester);
      if (editor == 'crop') {
        await photo.open(crop, transform: transform);
      } else {
        await photo.preview(crop, transform);
      }
      return photo;
    }

    testWidgets('$editor follows a drag and its inverse after rotation', (
      tester,
    ) async {
      final photo = await setup(tester);
      final before = await photo.region(_square);
      const delta = Offset(46, 31);
      await tester.dragFrom(_square.center, delta);
      await tester.pumpAndSettle();
      expect(
        (await photo.snapshot())(_square.center + delta),
        within(distance: 2, from: before[4]),
      );
      await tester.dragFrom(_square.center + delta, -delta);
      await tester.pumpAndSettle();
      _samePixels(await photo.region(_square), before);
    }, variant: _android);

    testWidgets('$editor can add a second finger during a pan', (tester) async {
      final photo = await setup(tester);
      final first = await tester.startGesture(
        _square.center - const Offset(80, 0),
      );
      const pan = Offset(36, 24);
      await first.moveBy(pan);
      await tester.pump();
      final before = await photo.snapshot();
      final anchor = _square.center + pan;
      final second = await tester.startGesture(anchor + const Offset(80, 0));
      await first.moveBy(const Offset(-35, 0));
      await second.moveBy(const Offset(35, 0));
      await tester.pump();
      final pinch = await photo.snapshot();
      expect(pinch(anchor), within(distance: 2, from: before(anchor)));
      await second.up();
      await first.moveBy(-pan);
      await tester.pump();
      await first.up();
      await tester.pumpAndSettle();
      final after = await photo.snapshot();
      expect(after(anchor - pan), within(distance: 2, from: pinch(anchor)));
    }, variant: _android);

    testWidgets(
      '$editor keeps the pinch anchor and pans with the remaining finger',
      (tester) async {
        final photo = await setup(tester);
        final anchor = _square.center + const Offset(26, -15);
        const span = Offset(50, 0);
        final before = await photo.snapshot();
        final left = await tester.startGesture(anchor - span);
        final right = await tester.startGesture(anchor + span);
        for (var i = 0; i < 4; i++) {
          await left.moveBy(const Offset(-12.5, 0));
          await right.moveBy(const Offset(12.5, 0));
          await tester.pump();
        }
        final zoomed = await photo.snapshot();
        expect(zoomed(anchor), within(distance: 2, from: before(anchor)));
        expect(
          zoomed(anchor + span),
          within(distance: 2, from: before(anchor + span / 2)),
        );
        await left.up();
        await tester.pump();
        const delta = Offset(-54, 36);
        await right.moveBy(delta);
        await tester.pump();
        await right.up();
        await tester.pumpAndSettle();
        final after = await photo.snapshot();
        expect(
          after(anchor + delta),
          within(distance: 2, from: zoomed(anchor)),
        );
        expect(
          after(anchor + span + delta),
          within(distance: 2, from: zoomed(anchor + span)),
        );
      },
      variant: _android,
    );
  }
}

void _samePixels(List<Offset> actual, List<Offset> expected) {
  for (var i = 0; i < expected.length; i++) {
    expect(
      actual[i],
      within(distance: 2, from: expected[i]),
      reason: 'sample $i',
    );
  }
}

class _Photo {
  _Photo(this.tester);
  final WidgetTester tester;
  final key = GlobalKey();
  final bytes = _coordinates();
  late final image = wallpaperPhoto(bytes);
  late AppLocalizations l;
  PhotoCropResult? result;

  static Uint8List _coordinates() {
    // Red encodes source X, green source Y. Sampling the rendered pixels
    // catches reversed axes even when the edited values round-trip correctly.
    final pixels = img.Image(width: 240, height: 160);
    for (final pixel in pixels) {
      pixel
        ..r = pixel.x
        ..g = pixel.y
        ..b = 255;
    }
    return img.encodePng(pixels);
  }

  Rect get selection =>
      tester.widget<CropSelection>(find.byType(CropSelection)).selection;

  Rect get frame {
    final finder = find.byType(CropSelection);
    final rect = selection;
    final bounds = tester.getRect(finder);
    return Rect.fromLTWH(
      bounds.left + rect.left * bounds.width,
      bounds.top + rect.top * bounds.height,
      rect.width * bounds.width,
      rect.height * bounds.height,
    );
  }

  void _size(Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
  }

  Future<void> open(
    Rect crop, {
    Size size = const Size(352, 476),
    PhotoTransform transform = const PhotoTransform(),
  }) async {
    _size(size);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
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
                        initial: (crop: crop, transform: transform),
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    final open = find.text('Open');
    final context = tester.element(open);
    l = context.l10n;
    await tester.runAsync(() => precacheImage(image, context));
    await tap(open);
  }

  Future<void> tap(Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<Offset Function(Offset)> snapshot() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final rgba = (await tester.runAsync(() async {
      final shot = await boundary.toImage();
      final data = await shot.toByteData(format: ui.ImageByteFormat.rawRgba);
      shot.dispose();
      return data;
    }))!;
    final width = boundary.size.width.round();
    return (point) {
      final offset = (point.dy.floor() * width + point.dx.floor()) * 4;
      expect(
        rgba.getUint8(offset + 2),
        greaterThan(245),
        reason: 'exposed background',
      );
      return Offset(
        rgba.getUint8(offset).toDouble(),
        rgba.getUint8(offset + 1).toDouble(),
      );
    };
  }

  Future<List<Offset>> region([Rect? area, double inset = .05]) async {
    final rect = area ?? frame;
    final sample = await snapshot();
    return [
      for (final y in [inset, .5, 1 - inset])
        for (final x in [inset, .5, 1 - inset])
          sample(rect.topLeft.translate(rect.width * x, rect.height * y)),
    ];
  }

  Future<void> preview(Rect initial, PhotoTransform transform) async {
    _size(const Size(352, 476));
    final crop = ValueNotifier(initial);
    addTearDown(crop.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Stack(
            children: [
              Positioned.fromRect(
                rect: _square,
                child: WallpaperViewport(
                  bytes: bytes,
                  crop: crop,
                  transform: transform,
                  preview: (rect) => _surface(rect, transform),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.runAsync(
      () =>
          precacheImage(image, tester.element(find.byType(WallpaperViewport))),
    );
    await tester.pumpAndSettle();
  }

  Widget _surface(Rect crop, PhotoTransform transform) => WallpaperSurface(
    appearance: ChatAppearance(
      wallpaper: Wallpaper.custom,
      crop: crop,
      transform: transform,
    ),
    bytes: bytes,
    base: Colors.black,
    accent: Colors.blue,
  );

  Future<void> apply([Rect area = _square]) async {
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: Stack(
          alignment: Alignment.topLeft,
          children: [
            Positioned.fromRect(
              rect: area,
              child: _surface(result!.crop, result!.transform),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}
