// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The composer mirrors Telegram's `ChatActivityEnterView` inside its floating
// "input island" (docs/05 §3.2), so these lock the geometry both layers use:
// the 7dp/9dp card with 12dp corners, the 44dp slots, the 29dp smiley on its
// 42×38 tile, the microphone of the empty right-hand slot, and the 38dp send
// circle.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/chat_input_bar.dart';
import 'package:resonchat/ui_features/chat/glass_panel.dart';

/// `AppColors.light()` (day) accent — the fill of the send circle.
final _accent = const AppColors.light().accent;

/// The island's glass fill: the message panel, just short of opaque.
final _glass = const AppColors.light().pageBackground.withValues(alpha: 0.86);

Widget wrap(Widget child) => ProviderScope(
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppThemeTokens.light(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: Column(children: [const Spacer(), child])),
  ),
);

ChatInputBar bar({
  bool desktop = false,
  double? availableHeight,
  TextEditingController? controller,
  VoidCallback? onSend,
  VoidCallback? onSchedule,
  VoidCallback? onAttach,
  VoidCallback? onStickers,
  bool attachEnabled = true,
  bool stickersOpen = false,
}) => ChatInputBar(
  desktop: desktop,
  availableHeight: availableHeight,
  controller: controller ?? TextEditingController(),
  focusNode: FocusNode(),
  onChanged: (_) {},
  onSend: onSend ?? () {},
  onSchedule: onSchedule,
  onAttach: (_) => onAttach?.call(),
  onVoice: (_) async {},
  onStickers: onStickers ?? () {},
  stickersOpen: stickersOpen,
  attachEnabled: attachEnabled,
);

/// The closest ancestor [Container] of [of] — the tile behind a glyph.
Finder _containerAround(Finder of) =>
    find.ancestor(of: of, matching: find.byType(Container)).first;

void main() {
  testWidgets('desktop toolbar and multiline composer share send actions', (
    tester,
  ) async {
    var sent = 0;
    var scheduled = 0;
    await tester.pumpWidget(
      wrap(
        bar(desktop: true, onSend: () => sent++, onSchedule: () => scheduled++),
      ),
    );
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).minLines, 4);
    final send = find.widgetWithIcon(IconButton, Icons.send);
    expect(tester.widget<IconButton>(send).onPressed, isNull);
    final panel = find.ancestor(
      of: send,
      matching: find.byType(InputDecorator),
    );
    expect(find.descendant(of: panel, matching: field), findsOneWidget);
    expect(tester.widget<TextField>(field).decoration!.filled, isFalse);
    final before = tester.getRect(panel);
    for (final icon in [
      Icons.emoji_emotions_outlined,
      Icons.attach_file,
      Icons.schedule,
      Icons.mic,
    ]) {
      expect(tester.getRect(find.byIcon(icon)).bottom, lessThan(before.top));
    }
    expect(before.right - tester.getRect(send).right, 8);
    final inset = before.bottom - tester.getRect(send).bottom;
    expect(inset, 8);
    await tester.enterText(field, 'hello\nsecond\nthird\nfourth\nfifth');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.schedule));
    final after = tester.getRect(panel);
    expect(after.height, greaterThan(before.height));
    expect(after.right - tester.getRect(send).right, inset);
    expect(after.bottom - tester.getRect(send).bottom, inset);
    expect(after.intersect(tester.getRect(send)), tester.getRect(send));
    await tester.tap(send);
    expect(scheduled, 1);
    expect(sent, 1);
  });

  for (final desktop in [false, true]) {
    testWidgets(
      'large text keeps long drafts scrollable in short views (desktop: $desktop)',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final draft = TextEditingController(text: '1\n2\n3\n4\n5\n6');
        addTearDown(draft.dispose);
        for (final height in [220.0, 720.0]) {
          await tester.pumpWidget(
            wrap(
              bar(desktop: desktop, availableHeight: height, controller: draft),
            ),
          );
          await tester.pumpAndSettle();
          final field = tester.widget<TextField>(find.byType(TextField));
          expect(field.maxLines, height == 220 ? lessThanOrEqualTo(2) : 6);
          expect(field.minLines, lessThanOrEqualTo(field.maxLines!));
          expect(field.controller!.text, '1\n2\n3\n4\n5\n6');
        }
      },
    );
  }
  testWidgets('desktop composer leaves space for messages in short windows', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 480);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap(bar(desktop: true)));
    expect(tester.widget<TextField>(find.byType(TextField)).minLines, 2);
  });

  testWidgets('is a 12dp island: 7dp in from the sides, 9dp under it', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(bar()));

    // `ChatActivity.java:8431` puts the bar inside the island bubble with 7dp
    // of side margin; `INPUT_BUBBLE_BOTTOM` = 9dp keeps it off the inset.
    final outer = tester.widget<Padding>(
      find
          .descendant(
            of: find.byType(ChatInputBar),
            matching: find.byType(Padding),
          )
          .first,
    );
    expect(outer.padding, const EdgeInsets.fromLTRB(7, 0, 7, 9));

    // The mobile card keeps the glass fill over a blur of the transcript
    // (`ChatInputViewsContainer.java:27`, `:79`-`:88`).
    final card = tester.widget<GlassPanel>(find.byType(GlassPanel));
    expect(card.radius, AppDimens.cardRadius);
    expect(card.fill, _glass);
    expect(
      find.descendant(
        of: find.byType(GlassPanel),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );

    // Every icon slot is still `DEFAULT_HEIGHT` = 44dp.
    final slot = find
        .ancestor(of: find.byIcon(Icons.mic), matching: find.byType(SizedBox))
        .first;
    expect(tester.getSize(slot), const Size(44, 44));
  });

  testWidgets('smiley is 29dp on a 42×38 tile, the paperclip a 24dp glyph', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(bar()));

    // `emojiButton`: 44dp with `dp(7.5)` of padding.
    expect(
      tester.getSize(find.byIcon(Icons.emoji_emotions_outlined)),
      const Size(29, 29),
    );
    // `createInsetRoundRectDrawable(key_listSelector, dp(19), dp(1), dp(3))`:
    // the tile is 1dp off the sides and 3dp off the top and bottom.
    final tile = _containerAround(find.byIcon(Icons.emoji_emotions_outlined));
    expect(tester.getSize(tile), const Size(42, 38));
    final decoration =
        tester.widget<Container>(tile).decoration! as BoxDecoration;
    expect(
      decoration.color,
      const AppColors.light().textPrimary.withValues(alpha: 0.06),
    );
    expect(
      decoration.borderRadius,
      BorderRadius.circular(19),
      reason: '19dp radius is what rounds the reference tile',
    );

    // `msg_input_attach2`.
    expect(tester.getSize(find.byIcon(Icons.attach_file)), const Size(24, 24));
  });

  testWidgets('empty field: the right slot is a bare microphone, no circle', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(bar()));

    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byIcon(Icons.send), findsNothing);
    expect(find.byIcon(Icons.more_vert), findsNothing);
    expect(tester.getSize(find.byIcon(Icons.mic)), const Size(24, 24));

    // The record button is a plain glyph, so the slot carries no fill.
    expect(
      find.ancestor(
        of: find.byIcon(Icons.mic),
        matching: find.byType(Container),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'text swaps the microphone for the paper plane in the same slot',
    (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(wrap(bar(controller: controller)));

      controller.text = 'hello';
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.send), findsOneWidget);
      expect(find.byIcon(Icons.mic), findsNothing);
      final circle = find
          .ancestor(
            of: find.byIcon(Icons.send),
            matching: find.byType(Material),
          )
          .first;
      expect(tester.getSize(circle), const Size(38, 38));
      expect(tester.widget<Material>(circle).color, _accent);
    },
  );

  testWidgets('no upload slot: the microphone greys out instead of vanishing', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(bar(attachEnabled: false)));

    final icon = tester.widget<Icon>(find.byIcon(Icons.mic));
    expect(
      icon.color,
      const AppColors.light().textSecondary.withValues(alpha: 0.5),
    );
    expect(
      find.byIcon(Icons.mic),
      findsOneWidget,
      reason: 'the record slot greys out rather than dropping out',
    );
  });

  testWidgets('open sticker panel turns the smiley into a keyboard glyph', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(bar(stickersOpen: true)));
    expect(find.byIcon(Icons.keyboard_outlined), findsOneWidget);
    expect(find.byIcon(Icons.emoji_emotions_outlined), findsNothing);
  });

  testWidgets('the field is borderless, 18dp, six lines, with the hint', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(bar()));

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration!.border, InputBorder.none);
    expect(field.decoration!.hintText, 'Message');
    expect(field.style!.fontSize, 18);
    expect(field.maxLines, 6);
    expect(field.minLines, 1);
  });

  testWidgets('holding send opens scheduling without sending the draft', (
    tester,
  ) async {
    final actions = <String>[];
    final controller = TextEditingController(text: 'later');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      wrap(
        bar(
          controller: controller,
          onSend: () => actions.add('send'),
          onSchedule: () => actions.add('schedule'),
        ),
      ),
    );
    await tester.longPress(find.byIcon(Icons.send));
    expect(actions, ['schedule']);
    expect(controller.text, 'later');
    await tester.tap(find.byIcon(Icons.send));
    expect(actions, ['schedule', 'send']);
  });

  testWidgets('taps reach send, attach, and the sticker panel', (tester) async {
    var sent = 0, attached = 0, stickers = 0;
    final controller = TextEditingController(text: 'hi');
    await tester.pumpWidget(
      wrap(
        bar(
          controller: controller,
          onSend: () => sent++,
          onAttach: () => attached++,
          onStickers: () => stickers++,
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.send));
    await tester.tap(find.byIcon(Icons.attach_file));
    await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
    await tester.pump();

    expect(sent, 1);
    expect(attached, 1);
    expect(stickers, 1);
  });

  testWidgets('attach is inert without an upload slot', (tester) async {
    var attached = 0;
    await tester.pumpWidget(
      wrap(bar(attachEnabled: false, onAttach: () => attached++)),
    );

    await tester.tap(find.byIcon(Icons.attach_file));
    await tester.pump();
    expect(attached, 0);
  });
}
