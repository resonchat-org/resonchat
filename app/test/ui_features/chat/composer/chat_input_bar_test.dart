// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The composer mirrors Telegram's `ChatActivityEnterView` inside its floating
// "input island", so these lock the geometry both layers use:
// the 7dp/9dp card with 12dp corners, the 44dp slots, the 29dp smiley on its
// 42×38 tile, the microphone of the empty right-hand slot, and the 38dp send
// circle.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/chat_preferences.dart';
import 'package:resonchat/ui_core/theme/glass_surface.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/composer/chat_composer.dart';
import 'package:resonchat/ui_features/chat/composer/chat_input_bar.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';

/// `AppColors.light()` (day) accent — the fill of the send circle.
final _accent = AppThemeTokens.light().colorScheme.primary;

/// The island's shared glass fill.
final _glass = chatBarGlassFill(AppThemeTokens.light().colorScheme);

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
  VoidCallback? onEditLast,
  ValueChanged<int>? onReplyCycle,
  VoidCallback? onEscape,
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
  onEditLast: onEditLast,
  onReplyCycle: onReplyCycle,
  onEscape: onEscape,
);

Future<void> pressWith(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  LogicalKeyboardKey? modifier,
  bool shift = false,
}) async {
  if (modifier != null) {
    await tester.sendKeyDownEvent(modifier);
  }
  if (shift) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.sendKeyEvent(key);
  if (shift) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }
  if (modifier != null) {
    await tester.sendKeyUpEvent(modifier);
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Escape cancels a pending mic press before the composer handles it',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      final permission = Completer<bool>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.record/messages'),
        (call) async {
          if (call.method == 'hasPermission') return permission.future;
          return null;
        },
      );
      var escaped = 0;
      await tester.pumpWidget(
        wrap(bar(desktop: true, onEscape: () => escaped++)),
      );
      await tester.tap(find.byType(EditableText));
      await tester.pump();
      final center = tester.getCenter(find.byIcon(Icons.mic));
      final secondary = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      expect(calls.recording, isFalse);
      await secondary.up();
      final mic = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(calls.recording, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(escaped, 0);
      permission.complete(false);
      await tester.pump();
      await mic.up();
      await tester.pumpAndSettle();
      expect(calls.recording, isFalse);
      expect(find.byType(SnackBar), findsNothing);
      await tester.tap(find.byType(EditableText));
      await pressWith(tester, LogicalKeyboardKey.escape);
      expect(escaped, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'composer keeps ASCII digits in the text font and preserves IME composition',
    (tester) async {
      final input = ChatComposer();
      addTearDown(input.dispose);
      await tester.pumpWidget(wrap(bar(desktop: true, controller: input)));
      final field = find.byType(EditableText);
      final style = tester.widget<EditableText>(field).style;
      input.value = const TextEditingValue(
        text: '12中🙂3️⃣45',
        composing: TextRange(start: 2, end: 3),
      );
      for (final composing in [false, true]) {
        final span = input.buildTextSpan(
          context: tester.element(field),
          style: style,
          withComposing: composing,
        );
        expect(span.toPlainText(), input.text);
        final runs = span.children!.cast<TextSpan>();
        for (final run in [runs.first, runs.last]) {
          expect(run.style!.fontFamily, style.fontFamily);
          expect(
            run.style!.fontFamilyFallback ?? [],
            isNot(contains(kColorEmojiFallback.first)),
          );
        }
        expect(
          runs.singleWhere((s) => s.text == '🙂3️⃣').style!.fontFamily,
          kColorEmojiFallback.first,
        );
        if (composing) {
          expect(
            runs.singleWhere((s) => s.text == '中').style!.decoration,
            TextDecoration.underline,
          );
        }
      }
    },
  );

  testWidgets('desktop composer matches Telegram Desktop single-row layout', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 600);
    addTearDown(tester.view.reset);
    var sent = 0;
    var scheduled = 0;
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      wrap(
        bar(
          desktop: true,
          controller: controller,
          onSend: () => sent++,
          onSchedule: () => scheduled++,
        ),
      ),
    );
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).minLines, 1);
    final pill = find.byKey(const ValueKey('desktop-composer-field'));
    expect(pill, findsOneWidget);
    expect(find.byType(GlassPanel), findsNothing);
    // Attach is left of the field pill; emoji toggle is inside the pill.
    expect(
      tester.getRect(find.byIcon(Icons.attach_file)).right,
      lessThanOrEqualTo(tester.getRect(pill).left),
    );
    expect(
      find.descendant(
        of: pill,
        matching: find.byIcon(Icons.emoji_emotions_outlined),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.send), findsNothing);
    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byIcon(Icons.schedule), findsNothing);

    await tester.enterText(field, 'hello\nsecond\nthird\nfourth\nfifth');
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.send), findsOneWidget);
    expect(find.byIcon(Icons.mic), findsNothing);
    expect(find.byIcon(Icons.schedule), findsOneWidget);
    final send = find.byIcon(Icons.send);
    expect(tester.getRect(send).left, greaterThan(tester.getRect(pill).right));
    expect(
      tester.getRect(find.byIcon(Icons.schedule)).right,
      lessThanOrEqualTo(tester.getRect(send).left),
    );
    await tester.tap(find.byIcon(Icons.schedule));
    expect(scheduled, 1);
    expect(sent, 0);
    await tester.tap(send);
    expect(sent, 1);
  });

  testWidgets(
    'desktop composer follows Enter / Ctrl+Enter preference and Shift+Enter newline',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      final controller = TextEditingController(text: 'hello');
      addTearDown(controller.dispose);
      var sent = 0;
      await tester.pumpWidget(
        wrap(bar(desktop: true, controller: controller, onSend: () => sent++)),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      // Default: Ctrl+Enter sends, plain Enter does not.
      await pressWith(tester, LogicalKeyboardKey.enter);
      expect(sent, 0);
      await pressWith(
        tester,
        LogicalKeyboardKey.enter,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(sent, 1);

      // Toggle the setting live: plain Enter and Ctrl+Enter send, while
      // Shift+Enter stays reserved for a new line.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatInputBar)),
      );
      await container.read(sendWithEnterProvider.notifier).setEnabled(true);
      await tester.pumpAndSettle();
      await pressWith(tester, LogicalKeyboardKey.enter, shift: true);
      expect(sent, 1);
      await pressWith(tester, LogicalKeyboardKey.enter);
      expect(sent, 2);
      await pressWith(
        tester,
        LogicalKeyboardKey.enter,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(sent, 3);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'desktop composer keys: Up edits last, Ctrl+Up/Down cycles reply, Esc dismisses, Ctrl+O attaches',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var edits = 0;
      var attaches = 0;
      var escapes = 0;
      final directions = <int>[];
      await tester.pumpWidget(
        wrap(
          bar(
            desktop: true,
            controller: controller,
            onEditLast: () => edits++,
            onReplyCycle: directions.add,
            onEscape: () => escapes++,
            onAttach: () => attaches++,
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await pressWith(tester, LogicalKeyboardKey.arrowUp);
      expect(edits, 1);
      await pressWith(
        tester,
        LogicalKeyboardKey.arrowUp,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      await pressWith(
        tester,
        LogicalKeyboardKey.arrowDown,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(directions, [-1, 1]);
      await pressWith(tester, LogicalKeyboardKey.escape);
      expect(escapes, 1);
      await pressWith(
        tester,
        LogicalKeyboardKey.keyO,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(attaches, 1);

      // With text, Up moves the caret and must not enter edit mode.
      controller.text = 'line one\nline two';
      await tester.pumpAndSettle();
      final before = edits;
      await pressWith(tester, LogicalKeyboardKey.arrowUp);
      expect(edits, before);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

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
    expect(tester.widget<TextField>(find.byType(TextField)).minLines, 1);
  });

  test('chat bars have a more transparent tint than other glass panels', () {
    for (final theme in [AppThemeTokens.light(), AppThemeTokens.dark()]) {
      final scheme = theme.colorScheme;
      final fill = chatBarGlassFill(scheme);
      expect(fill.withValues(alpha: 1), scheme.surfaceContainerHigh);
      expect(fill.a, lessThan(glassFillColor(scheme).a));
    }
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

    // The mobile composer is Nagram's translucent blurred glass island.
    final card = tester.widget<GlassPanel>(find.byType(GlassPanel));
    expect(card.radius, 22);
    expect(card.fill, _glass);
    expect(
      find.descendant(
        of: find.byType(GlassPanel),
        matching: find.byType(GlassSurface),
      ),
      findsOneWidget,
    );

    // Every icon slot is still `DEFAULT_HEIGHT` = 44dp.
    final slot = find
        .ancestor(of: find.byIcon(Icons.mic), matching: find.byType(SizedBox))
        .first;
    expect(tester.getSize(slot), const Size(44, 44));
  });

  testWidgets('smiley is a bare 29dp glyph, the paperclip a 24dp glyph', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(bar()));

    // `emojiButton`: 44dp with `dp(7.5)` of padding.
    expect(
      tester.getSize(find.byIcon(Icons.emoji_emotions_outlined)),
      const Size(29, 29),
    );
    // Nagram capsule: a bare glyph inside the tonal pill, no square tile.
    expect(
      find.ancestor(
        of: find.byIcon(Icons.emoji_emotions_outlined),
        matching: find.byType(Container),
      ),
      findsNothing,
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
      AppThemeTokens.light().colorScheme.onSurfaceVariant.withValues(
        alpha: 0.5,
      ),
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

  testWidgets('the hint is centred in a full-height composer field', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(bar()));
    final fieldFinder = find.byType(TextField);
    final field = tester.widget<TextField>(fieldFinder);
    expect(field.textAlignVertical, TextAlignVertical.center);
    expect(field.decoration!.constraints?.minHeight, 44);
    final hint = find.text('Message');
    expect(hint, findsOneWidget);
    expect(
      (tester.getCenter(hint).dy - tester.getCenter(fieldFinder).dy).abs(),
      lessThan(2),
    );
    await tester.pumpWidget(wrap(bar(desktop: true)));
    final desktopField = find.byType(TextField);
    final desktopHint = tester.getCenter(find.text('Message')).dy;
    expect(
      (desktopHint - tester.getCenter(desktopField).dy).abs(),
      lessThan(2),
    );
    final attach = tester.getCenter(find.byIcon(Icons.attach_file)).dy;
    final mic = tester.getCenter(find.byIcon(Icons.mic)).dy;
    final emoji = tester
        .getCenter(find.byIcon(Icons.emoji_emotions_outlined))
        .dy;
    expect(
      (desktopHint - attach).abs(),
      lessThan(1.5),
      reason: 'attach=$attach hint=$desktopHint',
    );
    expect(
      (desktopHint - mic).abs(),
      lessThan(1.5),
      reason: 'mic=$mic hint=$desktopHint',
    );
    expect(
      (desktopHint - emoji).abs(),
      lessThan(1.5),
      reason: 'emoji=$emoji hint=$desktopHint',
    );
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
