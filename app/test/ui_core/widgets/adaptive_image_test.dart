// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:resonchat/media/image.dart';
import 'package:resonchat/ui_core/widgets/adaptive_image.dart';

void main() {
  test('contain and cover preserve aspect ratio without upscaling', () {
    final bytes = Uint8List(0);
    final contain = DisplayImage(bytes, const Size(200, 100));
    final cover = DisplayImage(bytes, contain.pixels, cover: true);
    expect(contain.target(400, 400).height, 100);
    expect(cover.target(400, 400).width, 200);
    expect(contain.target(800, 100).width, 200);
    expect(cover.target(800, 100).height, 100);
    expect(contain.target(40, 20).height, 20);
    expect(contain, isNot(cover));
  });

  testWidgets('zoom and resize settle once, pan and zoom out reuse pixels', (
    tester,
  ) async {
    final controller = TransformationController();
    addTearDown(controller.dispose);
    final requests = <Size>[];
    Widget preview(double width) => MediaQuery(
      data: const MediaQueryData(devicePixelRatio: 2),
      child: DecodeSizeBuilder(
        size: Size(width, 100),
        zoom: controller,
        builder: (pixels) {
          if (requests.lastOrNull != pixels) requests.add(pixels);
          return const SizedBox();
        },
      ),
    );
    await tester.pumpWidget(preview(120));
    for (var i = 2; i <= 5; i++) {
      controller.value = Matrix4.diagonal3Values(i.toDouble(), i.toDouble(), 1);
      await tester.pump(const Duration(milliseconds: 70));
    }
    expect(requests, [const Size(240, 200)]);
    await tester.pump(const Duration(milliseconds: 150));
    expect(requests.last, const Size(1200, 1000));
    controller.value = controller.value.clone()..translateByDouble(10, 0, 0, 1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(requests.length, 2);
    controller.value = Matrix4.identity();
    await tester.pump(const Duration(milliseconds: 300));
    expect(requests.length, 2);
    await tester.pumpWidget(preview(720));
    await tester.pumpWidget(preview(740));
    await tester.pump(const Duration(milliseconds: 200));
    expect(requests.last, const Size(1480, 200));
    await tester.pumpWidget(preview(800));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
    expect(requests.length, 3);
  });

  testWidgets('a large encoded PNG decodes to the physical size of the tile', (
    tester,
  ) async {
    final bytes = img.encodePng(img.Image(width: 3000, height: 1500));
    const key = ValueKey('preview');
    Widget wrap(Widget child) => MediaQuery(
      data: const MediaQueryData(devicePixelRatio: 2),
      child: Center(
        key: key,
        child: SizedBox.square(dimension: 60, child: child),
      ),
    );
    await tester.pumpWidget(wrap(const SizedBox()));
    final provider = DisplayImage(bytes, const Size.square(120));
    await tester.runAsync(
      () => precacheImage(
        provider,
        tester.element(find.byKey(key)),
      ).timeout(const Duration(seconds: 10)),
    );
    await tester.pumpWidget(wrap(AdaptiveImage(bytes)));
    expect(tester.widget<Image>(find.byType(Image)).image, provider);
    final decoded = tester.widget<RawImage>(find.byType(RawImage)).image!;
    expect((decoded.width, decoded.height), (120, 60));
    expect(provider.cachedPreview, provider);

    final controller = TransformationController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(wrap(AdaptiveImage(bytes, zoom: controller)));
    expect(tester.widget<Image>(find.byType(Image)).image, provider);
    final detail = DisplayImage(bytes, const Size.square(240), viewer: true);
    expect(provider.satisfies(detail), isFalse);
    await tester.runAsync(
      () => precacheImage(
        detail,
        tester.element(find.byKey(key)),
      ).timeout(const Duration(seconds: 10)),
    );
    controller.value = Matrix4.diagonal3Values(2, 2, 1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<Image>(find.byType(Image)).image, detail);
    await tester.pumpWidget(const SizedBox());
    expect(imageCache.containsKey(detail), isFalse);
    expect(imageCache.containsKey(provider), isTrue);
    expect(detail.cachedPreview, provider);
  });
}
