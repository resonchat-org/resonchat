// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/sticker_library.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_image.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/media/crop_selection.dart';
import 'package:resonchat/ui_features/chat/media/photo_editor.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_album_dialogs.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_panel.dart';

StickerPackRecord _record() {
  final uri = buildPackUri(
    publisher: 'romeo@montague.lit',
    itemId: 'EpRv28DHHzFrE4zd%2BxaNpVb4',
  )!;
  return StickerPackRecord(
    pack: StickerPack(
      uri: uri,
      publisher: 'romeo@montague.lit',
      node: kStickerPubsubNode,
      itemId: 'EpRv28DHHzFrE4zd+xaNpVb4',
      name: 'Marsey',
      summary: 'Cats',
      items: const [
        StickerItem(
          id: 'one',
          description: '😘',
          mediaType: 'image/png',
          size: 4,
          width: 512,
          height: 512,
          sources: ['https://download.montague.lit/kiss.png'],
        ),
      ],
    ),
  );
}

void main() {
  late AccountDatabase database;
  late StickerLibrary library;
  setUp(() async {
    database = AccountDatabase(NativeDatabase.memory());
    library = StickerLibrary(database);
    addTearDown(database.close);
    await database.stickersDao.albumStickers();
  });

  test('a crop preserves shape, removes transparent padding and fits XMPP', () {
    final image = img.Image(width: 20, height: 10);
    img.fillRect(
      image,
      x1: 10,
      x2: 19,
      y1: 0,
      y2: 9,
      color: img.ColorRgb8(255, 0, 0),
    );
    final bytes = img.encodePng(image);
    expect(inspectStickerImage(bytes)!.ready, isTrue);
    final crop = renderStickerCrop((bytes, const Rect.fromLTRB(.5, 0, 1, 1)));
    expect(inspectStickerImage(crop.bytes)!.ready, isTrue);
    expect(img.decodePng(crop.bytes)!.getPixel(0, 0).r, 255);
    final full = renderStickerCrop((bytes, CropSelection.full));
    expect(inspectStickerImage(full.bytes)!.ready, isTrue);
    final shaped = img.decodePng(full.bytes)!;
    expect(shaped.width, 20);
    expect(shaped.height, 10);
    expect(shaped.getPixel(0, 0).a, 255);
    expect(shaped.getPixel(19, 9).r, 255);

    final padded = img.Image(width: 20, height: 20, numChannels: 4);
    img.fillRect(
      padded,
      x1: 5,
      x2: 14,
      y1: 5,
      y2: 14,
      color: img.ColorRgba8(255, 0, 0, 255),
    );
    final trimmed = renderStickerCrop((
      img.encodePng(padded),
      CropSelection.full,
    ));
    final trimmedImage = img.decodePng(trimmed.bytes)!;
    expect(trimmedImage.width, 10);
    expect(trimmedImage.height, 10);
    expect(trimmedImage.getPixel(0, 0).a, 255);
    expect(trimmedImage.getPixel(9, 9).r, 255);
    expect(img.decodePng(bytes)!.width, 20);
  });

  testWidgets(
    'sticker selection starts with the whole image and waits for Apply',
    (tester) async {
      final bytes = img.encodePng(img.Image(width: 20, height: 10));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: StickerCropEditor(bytes)),
        ),
      );
      await tester.runAsync(
        () => precacheImage(
          ResizeImage(MemoryImage(bytes), width: 1000),
          tester.element(find.byType(StickerCropEditor)),
        ),
      );
      await tester.pumpAndSettle();
      final frame = find.byType(CropSelection);
      expect(tester.widget<CropSelection>(frame).selection, CropSelection.full);
      expect(tester.getSize(frame).aspectRatio, closeTo(2, .01));
      await tester.dragFrom(
        tester.getTopLeft(frame) + const Offset(2, 2),
        const Offset(80, 50),
      );
      await tester.pumpAndSettle();
      final selected = tester.widget<CropSelection>(frame).selection;
      expect(selected.left, greaterThan(0));
      expect(selected.top, greaterThan(0));
      expect(find.text('Apply'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    },
  );

  for (final (desktop, dark) in [(false, false), (true, false), (true, true)]) {
    testWidgets(
      'picker tabs and send mode at large text scale, desktop=$desktop dark=$dark',
      (tester) async {
        var image = false;
        final theme = dark ? AppThemeTokens.dark() : AppThemeTokens.light();
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            locale: dark ? const Locale('zh') : const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(desktop ? 1200 : 320, 800),
                textScaler: const TextScaler.linear(1.3),
              ),
              child: Scaffold(
                body: SizedBox(
                  width: desktop ? 780 : 320,
                  height: 300,
                  child: StatefulBuilder(
                    builder: (context, setState) => StickerPanel(
                      library: library,
                      desktop: desktop,
                      asImage: image,
                      onModeChanged: (v) => setState(() => image = v),
                      onInsert: (_) {},
                      onSend: (_) {},
                      onAdd: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final bar = find.byType(TabBar).first;
        final l = tester.element(bar).l10n;
        final tabs = tester.widget<TabBar>(bar);
        final bounds = tester.getRect(bar);
        expect(bounds.height, greaterThanOrEqualTo(kMinInteractiveDimension));
        final indicator = tabs.indicator! as ShapeDecoration;
        expect(indicator.shape, isA<StadiumBorder>());
        expect(indicator.color, theme.colorScheme.primary);
        expect(tabs.labelColor, theme.colorScheme.onPrimary);
        if (desktop) {
          expect(bounds.height, kMinInteractiveDimension);
          final tab = Rect.fromLTWH(0, 0, bounds.width / 3, bounds.height);
          final inset = tabs.indicatorPadding.resolve(TextDirection.ltr);
          expect(inset.deflateRect(tab).size, const Size(88, 32));
        } else {
          expect(bounds.width, 320 - 16);
          expect(tabs.indicatorPadding, EdgeInsets.zero);
        }
        // The area outside the compact indicator still activates the tab.
        await tester.tapAt(
          Offset(tester.getCenter(find.text(l.stickers)).dx, bounds.top + 2),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(l.stickerModeSticker));
        await tester.pumpAndSettle();
        expect(find.text(l.stickerModeImage), findsOneWidget);
        expect(find.byTooltip(l.stickerAddPack), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }

  testWidgets('pack strip switches between saved and installed packs', (
    tester,
  ) async {
    final sent = <StickerItem>[];
    final loaded = <StickerItem>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 340,
            height: 280,
            child: StickerPanel(
              library: library,
              packs: Stream.value([_record()]),
              onInsert: (_) {},
              onSend: (source) =>
                  sent.add((source as PackSticker).record.pack.items.single),
              onAdd: (_) {},
              onLoadPackItem: (item) async {
                loaded.add(item);
                return null;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stickers'));
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Marsey'), findsOneWidget);

    await tester.tap(find.text('Emoji'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stickers'));
    await tester.pumpAndSettle();
    expect(find.text('Marsey'), findsOneWidget);

    await tester.tap(find.text('Marsey'));
    await tester.pumpAndSettle();
    expect(find.text('😘'), findsOneWidget);
    await tester.tap(find.text('😘'));
    await tester.pumpAndSettle();
    expect(sent.single.description, '😘');
    expect(loaded.single.id, 'one');
    // An unavailable image can still be sent, but saving needs the bytes.
    await tester.longPress(find.text('😘'));
    await tester.pumpAndSettle();
    expect(loaded.map((item) => item.id), ['one', 'one']);
    expect(sent, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets(
    'long press keeps the original album selected and adds other albums',
    (tester) async {
      final albumId = (await database.stickersDao.saveStickerAlbum('Cats'))!;
      final bytes = img.encodePng(img.Image(width: 8, height: 8));
      final saved = await database.stickersDao.addSticker(
        image: bytes,
        mime: 'image/png',
      );
      Set<int>? published;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeTokens.dark(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              height: 300,
              child: StickerPanel(
                library: library,
                onInsert: (_) {},
                onAdd: (_) {},
                onSend: (_) {},
                onPublishAlbum: (p, ids) {
                  expect(p.id, albumId);
                  published = ids;
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Stickers'));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(Image).first);
      await tester.pumpAndSettle();
      final boxes = find.byType(CheckboxListTile);
      expect(tester.widgetList<CheckboxListTile>(boxes).map((e) => e.value), [
        true,
        false,
      ]);
      await tester.tap(boxes.last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(await database.stickersDao.stickerAlbumIds(saved.resourceId), {
        defaultStickerAlbumId,
        albumId,
      });
      await tester.longPress(find.text('Cats'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Publish this pack'));
      await tester.pumpAndSettle();
      expect(published, {saved.resourceId});
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    },
  );

  testWidgets('saving a new image can target only a custom album', (
    tester,
  ) async {
    final id = (await database.stickersDao.saveStickerAlbum('Cats'))!;
    final bytes = img.encodePng(img.Image(width: 8, height: 8));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  saveStickerToAlbums(context, library, bytes, 'image/png'),
              child: const Text('Add'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cats'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(await database.stickersDao.albumStickers(), isEmpty);
    expect((await database.stickersDao.albumStickers(id)).single.image, bytes);
  });

  testWidgets('add pack opens import and create choices', (tester) async {
    var imported = 0;
    var published = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 340,
            height: 280,
            child: StickerPanel(
              library: library,
              packs: Stream.value(const <StickerPackRecord>[]),
              onInsert: (_) {},
              onSend: (_) {},
              onAdd: (_) {},
              onImportPack: () => imported++,
              onPublishAlbum: (_, _) => published++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stickers'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add image'), findsOneWidget);
    await tester.tap(find.byTooltip('Add sticker pack'));
    await tester.pumpAndSettle();
    expect(find.text('Import from link'), findsOneWidget);
    expect(find.text('Create local pack'), findsOneWidget);
    expect(find.text('Publish this pack'), findsNothing);
    expect(published, 0);
    await tester.tap(find.text('Import from link'));
    await tester.pumpAndSettle();
    expect(imported, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });
}
