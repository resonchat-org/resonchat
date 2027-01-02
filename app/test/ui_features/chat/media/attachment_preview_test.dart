// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/adaptive_image.dart';
import 'package:resonchat/ui_features/chat/media/attachment_preview.dart';
import 'package:resonchat/ui_features/chat/media/crop_selection.dart';
import 'package:resonchat/ui_features/chat/media/photo_editor.dart';

void main() {
  final photo = (
    name: 'test.png',
    bytes: img.encodePng(img.Image(width: 200, height: 100)),
  );
  setUp(() {
    final db = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(db);
    addTearDown(db.close);
  });
  Widget host(
    AttachmentPreview preview,
    ValueChanged<List<PendingAttachment>?> onResult, {
    ThemeData? theme,
  }) => MaterialApp(
    theme: theme,
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            onResult(
              await showAdaptiveForm<List<PendingAttachment>>(
                context: context,
                size: FormSize.large,
                builder: (_) => preview,
              ),
            );
          },
          child: const Text('Open'),
        ),
      ),
    ),
  );

  for (final animated in [false, true]) {
    testWidgets('preview and preserve original GIF, animated=$animated', (
      tester,
    ) async {
      final image = img.Image(width: 8, height: 8);
      if (animated) {
        image.addFrame().clear(img.ColorRgb8(255, 0, 0));
      }
      final bytes = img.encodeGif(image);
      final name = animated ? 'animation.GIF' : 'still.gif';
      expect(photoPreview(name), PhotoPreview.originalOnly);
      expect(photoPreview('file', bytes), PhotoPreview.originalOnly);
      List<PendingAttachment>? sent;
      await tester.pumpWidget(
        host(
          AttachmentPreview(
            [(name: name, read: () async => bytes)],
            single: (name: name, bytes: bytes),
          ),
          (result) => sent = result,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<AdaptiveImage>(find.byType(AdaptiveImage)).bytes,
        same(bytes),
      );
      expect(find.text('Image quality'), findsNothing);
      expect(find.text('Edit'), findsNothing);
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(sent!.single.name, name);
      final sentBytes = await sent!.single.read();
      expect(sentBytes, same(bytes));
      final frames = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(sentBytes);
        try {
          return codec.frameCount;
        } finally {
          codec.dispose();
        }
      });
      expect(frames, animated ? 2 : 1);
    });
  }

  testWidgets('closing the preview while reading a file cancels editing', (
    tester,
  ) async {
    final pending = Completer<Uint8List>();
    await tester.pumpWidget(
      host(
        AttachmentPreview([
          (name: 'photo.png', read: () => pending.future),
          (name: 'doc.pdf', read: () async => Uint8List(0)),
        ]),
        (result) => expect(result, isNull),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    pending.complete(photo.bytes);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PhotoEditor), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets(
    'mixed attachments offer editing only for images and send in order',
    (tester) async {
      var reads = 0;
      final files = [
        for (final name in ['document.pdf', 'photo.png'])
          (
            name: name,
            read: () async {
              reads++;
              return photo.bytes;
            },
          ),
      ];
      List<PendingAttachment>? sent;
      await tester.pumpWidget(
        host(AttachmentPreview(files), (result) => sent = result),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit'), findsOneWidget);
      expect(find.byType(PhotoEditor), findsNothing);
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(sent, orderedEquals(files));
      expect(reads, 0);
      expect(find.byType(PhotoEditor), findsNothing);
    },
  );

  testWidgets('editing the first photo leaves other attachments visible', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        AttachmentPreview([
          (name: photo.name, read: () async => photo.bytes),
          (name: 'doc.pdf', read: () async => Uint8List(1)),
        ]),
        (_) {},
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    Navigator.of(tester.element(find.byType(PhotoEditor))).pop(photo);
    await tester.pumpAndSettle();
    expect(find.text('doc.pdf'), findsOneWidget);
    expect(find.byType(AdaptiveImage), findsOneWidget);
  });

  testWidgets(
    'a GIF named as JPEG in a batch cannot be edited or recompressed',
    (tester) async {
      final gif = img.encodeGif(img.Image(width: 8, height: 8)..addFrame());
      await globalDatabase.preferencesDao.setPhotoQuality('small');
      List<PendingAttachment>? sent;
      await tester.pumpWidget(
        host(
          AttachmentPreview([
            (name: 'a.jpg', read: () async => gif),
            (name: 'b.jpg', read: () async => gif),
          ]),
          (files) => sent = files,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit').first);
      await tester.pumpAndSettle();
      expect(find.byType(PhotoEditor), findsNothing);
      expect(find.byTooltip('Edit'), findsOneWidget);
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      for (final file in sent!) {
        expect(await file.read(), same(gif));
      }
    },
  );

  for (final width in [320.0, 1200.0]) {
    testWidgets('preview sends directly and edits only on request at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      List<PendingAttachment>? sent;
      await tester.pumpWidget(
        host(
          AttachmentPreview([
            (name: photo.name, read: () async => photo.bytes),
          ], single: photo),
          (result) => sent = result,
          theme: width == 320 ? AppThemeTokens.light() : AppThemeTokens.dark(),
        ),
      );
      await tester.runAsync(
        () => precacheImage(
          ResizeImage(MemoryImage(photo.bytes), width: 1000),
          tester.element(find.text('Open')),
        ),
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Open'));
      expect(find.byType(PhotoEditor), findsNothing);
      await tap(find.text('Send'));
      expect(await sent!.single.read(), same(photo.bytes));
      await tap(find.text('Open'));
      await tap(find.text('Edit'));
      await tap(find.byTooltip('Crop'));
      final frame = find.byType(CropSelection);
      expect(tester.widget<CropSelection>(frame).selection, CropSelection.full);
      await tester.dragFrom(
        tester.getTopRight(frame) + const Offset(-2, 2),
        const Offset(-80, 35),
      );
      await tester.pumpAndSettle();
      final selected = tester.widget<CropSelection>(frame).selection;
      expect(selected.right, lessThan(1));
      await tester.dragFrom(
        tester.getTopLeft(frame) +
            Offset(
              selected.center.dx * tester.getSize(frame).width,
              selected.center.dy * tester.getSize(frame).height,
            ),
        const Offset(40, 0),
      );
      await tester.pumpAndSettle();
      final moved = tester.widget<CropSelection>(frame).selection;
      expect(moved.left, greaterThan(0));
      expect(moved.width, closeTo(selected.width, .001));
      await tester.dragFrom(
        tester.getBottomLeft(frame) +
            Offset(moved.center.dx * tester.getSize(frame).width, -2),
        const Offset(0, -45),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<CropSelection>(frame).selection.bottom, lessThan(1));
      if (width == 1200) {
        await tester.tap(find.text('Apply'));
        await tester.pump();
        for (var i = 0; i < 100 && frame.evaluate().isNotEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
      } else {
        await tap(find.text('Cancel').last);
      }
      expect(find.byType(CropSelection), findsNothing);
      await tap(find.text('Done'));
      await tap(find.text('Send'));
      final sentBytes = await sent!.single.read();
      if (width == 1200) {
        final cropped = img.decodePng(sentBytes)!;
        expect(cropped.width, lessThan(200));
        expect(cropped.height, lessThan(100));
      } else {
        expect(sentBytes, same(photo.bytes));
      }
    });
  }
}
