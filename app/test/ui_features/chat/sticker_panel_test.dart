// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/sticker_panel.dart';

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
              stickers: Stream.value(const <SavedSticker>[]),
              packs: Stream.value([_record()]),
              onInsert: (_) {},
              onSend: (_) {},
              onAdd: () {},
              onDelete: (_) {},
              onLoadPackItem: (record, item) async {
                loaded.add(item);
                return null;
              },
              onSendPackItem: (record, item) => sent.add(item),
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

    await tester.tap(find.text('Marsey'));
    await tester.pumpAndSettle();
    expect(find.text('😘'), findsOneWidget);
    await tester.tap(find.text('😘'));
    await tester.pumpAndSettle();
    expect(sent.single.description, '😘');
    expect(loaded.single.id, 'one');
  });

  testWidgets('add pack opens import and publish choices', (tester) async {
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
              stickers: Stream.value(const <SavedSticker>[]),
              packs: Stream.value(const <StickerPackRecord>[]),
              onInsert: (_) {},
              onSend: (_) {},
              onAdd: () {},
              onDelete: (_) {},
              onImportPack: () => imported++,
              onPublishSaved: () => published++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stickers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add sticker pack'));
    await tester.pumpAndSettle();
    expect(find.text('Import from link'), findsOneWidget);
    expect(find.text('Publish saved stickers'), findsOneWidget);
    await tester.tap(find.text('Import from link'));
    await tester.pumpAndSettle();
    expect(imported, 1);
  });
}
