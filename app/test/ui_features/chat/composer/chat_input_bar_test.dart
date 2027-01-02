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
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/glass_surface.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/composer/chat_composer.dart';
import 'package:resonchat/ui_features/chat/composer/chat_input_bar.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';

/// `AppColors.light()` (day) accent — the fill of the send circle.
final _accent = AppThemeTokens.light().colorScheme.primary;

/// The island's shared glass fill.
final _glass = chatBarGlassFill(AppThemeTokens.light().colorScheme);

Widget wrap(Widget child, {ThemeData? theme}) => ProviderScope(
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme ?? AppThemeTokens.light(),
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
  ValueChanged<AttachmentAction>? onAttach,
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
  onAttach: onAttach ?? (_) {},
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

  testWidgets('desktop tools sit above the field with send inside', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 600);
    addTearDown(tester.view.reset);
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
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
    final surface = find.byKey(const ValueKey('desktop-composer-bar'));
    expect(tester.getRect(surface).left, 0);
    expect(tester.getRect(surface).right, 900);
    expect(tester.getRect(surface).bottom, 600);
    expect(tester.widget<Material>(surface).borderRadius, isNull);
    expect(find.byType(GlassPanel), findsNothing);
    final attach = find.byIcon(Icons.attach_file);
    final emoji = find.byIcon(Icons.emoji_emotions_outlined);
    final mic = find.byIcon(Icons.mic);
    for (final control in [attach, field, emoji, mic]) {
      expect(find.descendant(of: surface, matching: control), findsOneWidget);
    }
    final editor = find.byKey(const ValueKey('desktop-composer-field'));
    expect(tester.getRect(surface).bottom - tester.getRect(editor).bottom, 16);
    final send = find.byIcon(Icons.send);
    for (final tool in [attach, emoji, mic]) {
      expect(tester.getRect(tool).bottom, lessThan(tester.getRect(editor).top));
    }
    expect(tester.getCenter(attach).dx, lessThan(100));
    final schedule = find.byIcon(Icons.schedule);
    expect(tester.getCenter(emoji).dx, greaterThan(750));
    expect(
      tester.getCenter(mic).dx,
      greaterThan(tester.getCenter(schedule).dx),
    );
    final micColor = tester.widget<Icon>(mic).color;
    final inactive = tester.widget<Icon>(send).color;
    final circle = find
        .ancestor(of: send, matching: find.byType(Material))
        .first;
    expect(tester.getSize(circle), const Size.square(32));
    expect(tester.getSize(editor).height, 44);
    await tester.tap(send);
    await tester.tap(schedule);
    expect(sent, 0);
    expect(scheduled, 0);

    for (final draft in ['hello', 'hello\nsecond']) {
      await tester.enterText(field, draft);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(editor);
      final button = tester.getRect(circle);
      expect(bounds.right - button.right, 6);
      expect(button.top - bounds.top, 6);
      expect(bounds.bottom - button.bottom, 6);
    }
    await tester.enterText(field, 'hello\nsecond\nthird\nfourth\nfifth');
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.send), findsOneWidget);
    expect(tester.widget<Icon>(mic).color, micColor);
    expect(tester.widget<Icon>(send).color, isNot(inactive));
    expect(find.descendant(of: editor, matching: send), findsOneWidget);
    expect(
      tester.getCenter(schedule).dx,
      greaterThan(tester.getCenter(emoji).dx),
    );
    expect(
      tester.getRect(schedule).bottom,
      lessThan(tester.getRect(editor).top),
    );
    expect(tester.getRect(editor).bottom - tester.getRect(circle).bottom, 6);
    expect(tester.getRect(send).top, greaterThan(tester.getRect(field).top));
    await tester.tap(find.byIcon(Icons.schedule));
    expect(scheduled, 1);
    expect(sent, 0);
    await tester.tap(send);
    expect(sent, 1);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('desktop bar follows the active palette at narrow width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    final controller = TextEditingController(text: '一条较长的消息，用来检查窄窗口中的换行。');
    addTearDown(controller.dispose);
    for (final (brightness, seed) in [
      (Brightness.light, Colors.green),
      (Brightness.dark, Colors.deepPurple),
    ]) {
      final theme = AppThemeTokens.fromSeed(seed, brightness);
      final scheme = theme.colorScheme;
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: bar(
                desktop: true,
                controller: controller,
                onSchedule: () {},
              ),
            ),
          ),
          theme: theme,
        ),
      );
      await tester.pumpAndSettle();
      final surface = find.byKey(const ValueKey('desktop-composer-bar'));
      final field = tester.widget<TextField>(find.byType(TextField));
      final background = tester.widget<Material>(surface).color;
      expect(background, scheme.surfaceContainer);
      expect(background, isNot(listTrayColorOf(tester.element(surface))));
      expect(field.style?.color, scheme.onSurface);
      expect(field.decoration?.hintStyle?.color, scheme.onSurfaceVariant);
      expect(field.cursorColor, scheme.primary);
      expect(tester.getSize(surface).width, 320);
      expect(find.byIcon(Icons.schedule).hitTestable(), findsOneWidget);
      expect(find.byIcon(Icons.send).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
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
      final attachments = <AttachmentAction>[];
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
            onAttach: attachments.add,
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
      expect(find.byType(PanelMenuReveal), findsOneWidget);
      expect(attachments, isEmpty);
      await pressWith(tester, LogicalKeyboardKey.arrowDown);
      await pressWith(tester, LogicalKeyboardKey.enter);
      expect(attachments, [AttachmentAction.image]);
      expect(find.byType(PanelMenuReveal), findsNothing);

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
    expect(
      tester
          .getSize(find.byKey(const ValueKey('desktop-composer-field')))
          .height,
      44,
    );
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

  testWidgets('mobile and desktop hints are vertically centered', (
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
    final desktopField = find.byKey(const ValueKey('desktop-composer-field'));
    final desktopHint = tester.getCenter(find.text('Message')).dy;
    expect(desktopHint, closeTo(tester.getCenter(desktopField).dy, 1));
    final attach = tester.getCenter(find.byIcon(Icons.attach_file)).dy;
    final mic = tester.getCenter(find.byIcon(Icons.mic)).dy;
    final emoji = tester
        .getCenter(find.byIcon(Icons.emoji_emotions_outlined))
        .dy;
    expect(attach, lessThan(desktopHint));
    expect(mic, closeTo(attach, 1.5));
    expect(emoji, closeTo(attach, 1.5));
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

  testWidgets(
    'desktop attachment hover reveals one menu without stealing draft focus',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      final actions = <AttachmentAction>[];
      final input = bar(desktop: true, onAttach: actions.add);
      await tester.pumpWidget(wrap(input));
      await tester.enterText(find.byType(TextField), 'draft');
      final clip = find.byIcon(Icons.attach_file);
      final l = tester.element(clip).l10n;
      final anchor = tester.getRect(find.byTooltip(l.attachFile));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(anchor.center);
      await tester.pump();
      final reveal = find.byType(PanelMenuReveal);
      final panel = tester.widget<PanelMenuReveal>(reveal);
      expect(panel.desktop, isTrue);
      expect(panel.shadow, isFalse);
      expect(
        tester.widget<AppMenuCard>(find.byType(AppMenuCard)).shadow,
        isTrue,
      );
      expect(panel.animation.status, AnimationStatus.forward);
      await tester.pumpAndSettle();
      expect(input.focusNode.hasFocus, isTrue);
      expect(actions, isEmpty);
      expect(find.text(l.images), findsOneWidget);
      expect(find.text(l.location), findsOneWidget);
      expect(find.text(l.pasteAttachment), findsOneWidget);
      final files = find.text(l.files);
      final card = tester.getRect(reveal);
      expect(card.bottom, lessThanOrEqualTo(anchor.top));
      await mouse.moveTo(
        Offset(anchor.center.dx, (card.bottom + anchor.top) / 2),
      );
      await tester.pump(const Duration(milliseconds: 50));
      final item = tester.getCenter(files);
      await mouse.moveTo(item);
      await tester.pump(const Duration(milliseconds: 500));
      expect(reveal, findsOneWidget);
      await mouse.down(item);
      await mouse.up();
      await tester.pump();
      expect(panel.animation.status, AnimationStatus.reverse);
      expect(actions, isEmpty);
      await tester.pumpAndSettle();
      expect(actions, [AttachmentAction.file]);
      expect(reveal, findsNothing);
      expect(input.controller.text, 'draft');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'desktop attachment hover dismisses on exit or Escape, second click chooses Files',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      var escaped = 0;
      final actions = <AttachmentAction>[];
      await tester.pumpWidget(
        wrap(
          bar(desktop: true, onAttach: actions.add, onEscape: () => escaped++),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      final center = tester.getCenter(find.byIcon(Icons.attach_file));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      final menu = find.byType(PanelMenuReveal);
      await mouse.moveTo(center);
      await tester.pumpAndSettle();
      await pressWith(tester, LogicalKeyboardKey.escape);
      expect(menu, findsNothing);
      expect(escaped, 0);
      await mouse.moveTo(Offset.zero);
      await mouse.moveTo(center);
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
      // Re-entering the card during dismissal keeps the same overlay alive.
      final card = tester.getCenter(menu);
      final original = tester.element(menu);
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 180));
      await mouse.moveTo(card);
      await tester.pumpAndSettle();
      expect(tester.element(menu), same(original));
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      await mouse.moveTo(center);
      await tester.pump();
      await mouse.down(center);
      await mouse.up();
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(actions, [AttachmentAction.file]);
      await mouse.moveTo(center);
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
      await tester.tapAt(const Offset(300, 50));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'narrow desktop attachment menu honors disabled uploads and reduced motion',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 300);
      addTearDown(tester.view.reset);
      Future<void> mount(bool enabled) => tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
                disableAnimations: true,
              ),
              child: Theme(
                data: AppThemeTokens.dark(),
                child: bar(desktop: true, attachEnabled: enabled),
              ),
            ),
          ),
        ),
      );
      await mount(false);
      final center = tester.getCenter(find.byIcon(Icons.attach_file));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(center);
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      final reveal = find.byType(PanelMenuReveal);
      expect(reveal, findsNothing);
      await mouse.moveTo(Offset.zero);
      await mount(true);
      await tester.tapAt(center);
      await tester.pump();
      expect(
        tester.widget<PanelMenuReveal>(reveal).animation.isCompleted,
        isTrue,
      );
      await mount(false);
      await tester.pumpAndSettle();
      expect(reveal, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'desktop attachment click opens the menu, then the trigger confirms Files',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      final actions = <AttachmentAction>[];
      await tester.pumpWidget(wrap(bar(desktop: true, onAttach: actions.add)));
      final clip = find.byIcon(Icons.attach_file);
      await tester.tap(clip);
      await tester.pumpAndSettle();
      expect(find.byType(PanelMenuReveal), findsOneWidget);
      expect(actions, isEmpty);
      await tester.tap(
        find.ancestor(
          of: find.byIcon(Icons.attach_file),
          matching: find.byType(IconButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PanelMenuReveal), findsNothing);
      expect(actions, [AttachmentAction.file]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'desktop attachment menu is a roomy icon list using the dynamic scheme '
      '(${brightness.name})',
      (tester) async {
        final prefs = GlobalDatabase(NativeDatabase.memory());
        installGlobalDatabase(prefs);
        addTearDown(prefs.close);
        final theme = AppThemeTokens.fromMaterialYou(
          ColorScheme.fromSeed(
            seedColor: const Color(0xFF00A884),
            brightness: brightness,
          ),
        );
        final scheme = theme.colorScheme;
        await tester.pumpWidget(wrap(bar(desktop: true), theme: theme));
        final l = tester.element(find.byIcon(Icons.attach_file)).l10n;
        await tester.tap(find.byIcon(Icons.attach_file));
        await tester.pumpAndSettle();

        final card = tester.widget<AppMenuCard>(find.byType(AppMenuCard));
        expect(card.cornerRadius, AppDimens.menuRadius);
        expect(card.padding, const EdgeInsets.symmetric(vertical: 6));
        final shapes = tester
            .widgetList<DecoratedBox>(
              find.descendant(
                of: find.byType(AppMenuCard),
                matching: find.byType(DecoratedBox),
              ),
            )
            .map((box) => box.decoration)
            .whereType<ShapeDecoration>();
        expect(shapes, isNotEmpty);
        expect(shapes.first.color, scheme.surfaceContainerHigh);

        final imageIcon = tester.widget<Icon>(
          find.byIcon(Icons.photo_library_outlined),
        );
        expect(imageIcon.color, scheme.onSurfaceVariant);
        expect(imageIcon.size, 22);
        final label = tester.widget<Text>(find.text(l.images));
        expect(label.style?.color, scheme.onSurface);
        final row = find.ancestor(
          of: find.text(l.images),
          matching: find.byType(InkWell),
        );
        expect(row, findsOneWidget);
        expect(tester.getSize(row).height, 40);
        expect(find.text(l.files), findsOneWidget);
        expect(find.text(l.location), findsOneWidget);
        expect(find.text(l.pasteAttachment), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  testWidgets('taps reach send, attach, and the sticker panel', (tester) async {
    var sent = 0, stickers = 0;
    final attachments = <AttachmentAction>[];
    final controller = TextEditingController(text: 'hi');
    await tester.pumpWidget(
      wrap(
        bar(
          controller: controller,
          onSend: () => sent++,
          onAttach: attachments.add,
          onStickers: () => stickers++,
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.send));
    final clip = find.byIcon(Icons.attach_file);
    final l = tester.element(clip).l10n;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(clip));
    await tester.pumpAndSettle();
    expect(find.text(l.location), findsNothing);
    await tester.tap(clip);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.location));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
    await tester.pump();

    expect(sent, 1);
    expect(attachments, [AttachmentAction.location]);
    expect(stickers, 1);
  });

  testWidgets('attach is inert without an upload slot', (tester) async {
    var attached = 0;
    await tester.pumpWidget(
      wrap(bar(attachEnabled: false, onAttach: (_) => attached++)),
    );

    await tester.tap(find.byIcon(Icons.attach_file));
    await tester.pump();
    expect(attached, 0);
  });
}
