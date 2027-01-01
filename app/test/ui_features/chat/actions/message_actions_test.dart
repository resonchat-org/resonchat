// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The message menu is a vertical list with a reaction row, not a grid
// of two-line cells. The trailing arrow swaps the action list for a full emoji
// picker; picking there is reported as `fromMore` so the caller can promote it
// into the front row.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/actions/message_actions.dart';

Widget wrap(Widget child, {bool accessible = false}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: accessible ? AppThemeTokens.dark() : AppThemeTokens.light(),
  builder: (context, content) => accessible
      ? MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.3),
            disableAnimations: true,
          ),
          child: content!,
        )
      : content!,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  home: child,
);

MessageActions allActions() => MessageActions.for_(
  mine: true,
  retracted: false,
  decrypted: true,
  addressable: true,
  pinned: false,
);

/// Pumps a page with a button that opens the menu and records its result.
Widget host(
  void Function(MessageMenuResult? result) onResult, {
  List<String>? quickReactions,
  MessageActions? actions,
  bool accessible = false,
  bool edited = false,
  Rect? pointerAnchor,
  Offset? pointer,
}) {
  return wrap(
    Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () async {
              final result = await showMessageMenu(
                context,
                actions: actions ?? allActions(),
                anchor: pointerAnchor ?? const Rect.fromLTWH(200, 400, 220, 60),
                preferSide: pointerAnchor == null,
                pointer: pointer,
                edited: edited,
                quickReactions: quickReactions ?? kQuickReactions,
              );
              onResult(result);
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
    accessible: accessible,
  );
}

Future<void> openPicker(WidgetTester tester) async {
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
  await tester.pumpAndSettle();
}

void main() {
  test('room private actions use direct retraction and never allow reactions or moderation', () {
    for (final mine in [true, false]) {
      final actions = MessageActions.for_(
        mine: mine,
        retracted: false,
        decrypted: true,
        addressable: true,
        pinned: false,
        groupchat: true,
        privateMessage: true,
        moderate: true,
        hasRoomStanzaId: false,
      );
      expect(actions.canReply, isTrue);
      expect(actions.canReact, isFalse);
      expect(actions.canRetract, mine);
    }
  });

  test(
    'received XMPP messages can be pinned regardless of author or editability',
    () {
      for (final groupchat in [false, true]) {
        final actions = MessageActions.for_(
          mine: false,
          retracted: false,
          decrypted: true,
          addressable: true,
          pinned: false,
          groupchat: groupchat,
          privateMessage: false,
        );
        expect(actions.canPin, isTrue, reason: groupchat ? 'group' : 'direct');
        expect(actions.canEdit, isFalse);
      }
      final ownFile = MessageActions.for_(
        mine: true,
        retracted: false,
        decrypted: true,
        addressable: true,
        pinned: false,
        editable: false,
      );
      expect(ownFile.canPin, isTrue);
      expect(ownFile.canEdit, isFalse);
    },
  );

  test('pin needs an unambiguous address and an unretracted message', () {
    for (final (addressable, unique, retracted) in [
      (false, true, false),
      (true, false, false),
      (true, true, true),
    ]) {
      final actions = MessageActions.for_(
        mine: false,
        retracted: retracted,
        decrypted: true,
        addressable: addressable,
        pinned: false,
        pinTargetUnique: unique,
      );
      expect(actions.canPin, isFalse);
    }
  });

  test('Matrix received and non-editable messages keep their old pin rule', () {
    final received = MessageActions.for_(
      mine: false,
      retracted: false,
      decrypted: true,
      addressable: true,
      pinned: false,
      matrix: true,
    );
    expect(received.canPin, isFalse);
    expect(received.canEdit, isFalse);
    final own = MessageActions.for_(
      mine: true,
      retracted: false,
      decrypted: true,
      addressable: true,
      pinned: false,
      matrix: true,
    );
    expect(own.canPin, isTrue);
    expect(own.canEdit, isTrue);
    final ownFile = MessageActions.for_(
      mine: true,
      retracted: false,
      decrypted: true,
      addressable: true,
      pinned: false,
      matrix: true,
      editable: false,
    );
    expect(ownFile.canPin, isFalse);
    expect(ownFile.canEdit, isFalse);
  });

  testWidgets('received XMPP menu offers pin without edit or retract', (
    tester,
  ) async {
    MessageMenuResult? result;
    await tester.pumpWidget(
      host(
        (picked) => result = picked,
        actions: MessageActions.for_(
          mine: false,
          retracted: false,
          decrypted: true,
          addressable: true,
          pinned: false,
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final l = tester.element(find.text('Open')).l10n;
    expect(find.text(l.pin), findsOneWidget);
    expect(find.text(l.edit), findsNothing);
    expect(find.text(l.retractMessage), findsNothing);
    await tester.tap(find.text(l.pin));
    await tester.pumpAndSettle();
    expect(result, isA<MessageMenuAction>());
    expect((result! as MessageMenuAction).action, MessageAction.pin);
  });

  testWidgets('a pinned received message offers unpin', (tester) async {
    MessageMenuResult? result;
    await tester.pumpWidget(
      host(
        (picked) => result = picked,
        actions: MessageActions.for_(
          mine: false,
          retracted: false,
          decrypted: true,
          addressable: true,
          pinned: true,
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final l = tester.element(find.text('Open')).l10n;
    expect(find.text(l.unpin), findsOneWidget);
    expect(find.text(l.pin), findsNothing);
    await tester.tap(find.text(l.unpin));
    await tester.pumpAndSettle();
    expect((result! as MessageMenuAction).action, MessageAction.pin);
  });

  testWidgets('Matrix received menu keeps pin hidden', (tester) async {
    await tester.pumpWidget(
      host(
        (_) {},
        actions: MessageActions.for_(
          mine: false,
          retracted: false,
          decrypted: true,
          addressable: true,
          pinned: false,
          matrix: true,
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final l = tester.element(find.text('Open')).l10n;
    expect(find.text(l.pin), findsNothing);
    expect(find.text(l.unpin), findsNothing);
  });
  testWidgets('a press outside a clipped bubble anchors to its visible edge', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host(
        (_) {},
        pointerAnchor: const Rect.fromLTRB(24, -400, 156, 72),
        pointer: const Offset(370, 40),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final shape = find
        .ancestor(
          of: find.byIcon(Icons.keyboard_arrow_down),
          matching: find.byType(ClipPath),
        )
        .first;
    final bar = tester.getRect(shape);
    expect(bar.top, 77);
    expect(
      tester
          .widget<ClipPath>(shape)
          .clipper!
          .getClip(bar.size)
          .contains(Offset(90 - bar.left, 4)),
      isTrue,
    );
    dismissActiveMessageMenu();
    await tester.pumpAndSettle();
  });

  testWidgets('desktop palette grows without jumping across the pointer', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(1000, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host((_) {}, pointerAnchor: const Rect.fromLTWH(440, 230, 1, 1)),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final bounds = find.byType(AnimatedSize);
    final resting = tester.getRect(bounds);
    final card = tester.getRect(find.byKey(const ValueKey('message-actions')));
    final metrics = AppMenuMetrics.of(tester.element(bounds));
    expect(card.top - resting.top - metrics.reactionHeight, 28);
    expect(card.center.dx, resting.center.dx);
    expect(resting.top, greaterThan(230));

    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.pump();
    // The width used to snap to 360 before the height could animate.
    expect(tester.getRect(bounds), resting);
    await tester.pumpAndSettle();
    final expanded = tester.getRect(bounds);
    expect(expanded.width, 360);
    expect(expanded.height, 440);
    expect(expanded.left, resting.left);
    expect(expanded.bottom, 642);
    final picker = find.byKey(const ValueKey('emoji-picker'));
    final mountedPicker = tester.element(picker);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.element(picker), same(mountedPicker));
    final collapsing = tester.getSize(bounds);
    expect(collapsing.width, inExclusiveRange(resting.width, expanded.width));
    expect(
      collapsing.height,
      inExclusiveRange(resting.height, expanded.height),
    );
    await tester.pumpAndSettle();
    expect(picker, findsNothing);
    expect(tester.getRect(bounds), resting);
  });

  testWidgets(
    'bottom clicks keep reactions below the actions next to the pointer',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(tester.view.reset);
      const pointer = Offset(620, 480);
      await tester.pumpWidget(
        host(
          (_) {},
          pointerAnchor: const Rect.fromLTRB(500, 300, 780, 485),
          pointer: pointer,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final bounds = find.byType(AnimatedSize);
      final menu = tester.getRect(bounds);
      final card = tester.getRect(
        find.byKey(const ValueKey('message-actions')),
      );
      final reactions = tester.getRect(find.byIcon(Icons.keyboard_arrow_down));
      expect(menu.bottom, pointer.dy - 5);
      expect(menu.right - 22, pointer.dx);
      expect(reactions.top, greaterThan(card.bottom));
      expect(card.top, menu.top);
      final tail = find
          .ancestor(
            of: find.byIcon(Icons.keyboard_arrow_down),
            matching: find.byType(ClipPath),
          )
          .first;
      final clip = tester.widget<ClipPath>(tail).clipper!;
      final size = tester.getSize(tail);
      expect(
        clip.getClip(size).contains(Offset(size.width - 22, size.height - 3)),
        isTrue,
      );
      expect(
        clip.getClip(size).contains(Offset(size.width / 2, size.height - 3)),
        isFalse,
      );

      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pumpAndSettle();
      expect(tester.getRect(bounds).bottom, menu.bottom);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.getRect(bounds), menu);
    },
  );

  testWidgets('removing the navigator resolves an open menu exactly once', (
    tester,
  ) async {
    final results = <MessageMenuResult?>[];
    await tester.pumpWidget(host(results.add));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('回复'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(results, [null]);
    dismissActiveMessageMenu();
    expect(results, [null]);
  });

  testWidgets(
    'back closes only the active message menu and clears its barrier',
    (tester) async {
      var closed = 0;
      await tester.pumpWidget(
        host((result) {
          expect(result, isNull);
          closed++;
        }),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(closed, 1);
      expect(find.text('回复'), findsNothing);
      expect(find.text('Open').hitTestable(), findsOneWidget);
      expect(Navigator.of(tester.element(find.text('Open'))).canPop(), isFalse);
    },
  );

  testWidgets(
    'menu and emoji search stay above the keyboard at large text sizes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 540);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(host((_) {}));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      final card = tester.getRect(
        find.byKey(const ValueKey('message-actions')),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('message-actions'))).width,
        AppDimens.actionMenuWidth,
      );
      expect(card.bottom, lessThanOrEqualTo(232));
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.search));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomRight(find.byKey(const ValueKey('emoji-picker'))).dy,
        lessThanOrEqualTo(232),
      );
      await tester.enterText(find.byType(TextField), 'cat');
      await tester.pumpAndSettle();
      expect(find.byType(GridView), findsOneWidget);
      dismissActiveMessageMenu();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('quick reactions live in the menu and return the emoji', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    MessageMenuResult? result;
    await tester.pumpWidget(host((picked) => result = picked));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // The row and the action list are in the same card, and every default is
    // a coloured glyph (the heart slot is 💗, not text-style ❤).
    expect(find.text('👍'), findsOneWidget);
    expect(find.text('💗'), findsOneWidget);
    expect(find.text('❤'), findsNothing);
    expect(find.text('回复'), findsOneWidget);
    expect(find.text('复制文本'), findsOneWidget);
    expect(find.byType(GridView), findsNothing);
    expect(
      tester.widget<Text>(find.text('👍')).style?.fontFamily,
      'Noto Color Emoji',
    );

    await tester.tap(find.text('👍'));
    await tester.pumpAndSettle();

    expect(result, isA<MessageMenuReaction>());
    expect((result! as MessageMenuReaction).emoji, '👍');
    expect((result! as MessageMenuReaction).fromMore, isFalse);
    // Choosing an emoji closes the menu.
    expect(find.text('回复'), findsNothing);
  });

  testWidgets(
    'mobile message menu shares desktop actions and shows edit state',
    (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(host((_) {}, edited: true));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final metrics = AppMenuMetrics.mobileMetrics;
      expect(metrics.radius, AppDimens.menuRadius);
      expect(metrics.rowMinHeight, 48);
      final card = find.byKey(const ValueKey('message-actions'));
      expect(
        find.descendant(of: card, matching: find.text('已编辑')),
        findsOneWidget,
      );
      expect(find.text('回复'), findsOneWidget);
      expect(find.text('复制文本'), findsOneWidget);
      expect(find.text('撤回'), findsOneWidget);
      expect(tester.getSize(card).width, AppDimens.actionMenuWidth);
    },
  );

  testWidgets('upper message taps anchor the tip regardless of action count', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 18);
    addTearDown(tester.view.reset);
    const pointer = Offset(358, 300);
    for (final mine in [false, true]) {
      await tester.pumpWidget(
        host(
          (_) {},
          actions: MessageActions.for_(
            mine: mine,
            retracted: false,
            decrypted: true,
            addressable: true,
            pinned: false,
            canTranslate: mine,
          ),
          pointerAnchor: const Rect.fromLTWH(180, 286, 226, 72),
          pointer: pointer,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final card = tester.getRect(
        find.byKey(const ValueKey('message-actions')),
      );
      final bar = tester.getRect(
        find
            .ancestor(
              of: find.byIcon(Icons.keyboard_arrow_down),
              matching: find.byType(ClipPath),
            )
            .first,
      );
      expect(bar.top, pointer.dy + 5);
      expect(card.top, greaterThan(bar.bottom));
      expect(tester.getCenter(find.text('👍')).dy, greaterThan(pointer.dy));
      dismissActiveMessageMenu();
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'mobile tail follows the press at all four edges and in the center',
    (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final pointer in const [
        Offset(44, 32),
        Offset(376, 32),
        Offset(44, 855),
        Offset(210, 450),
        Offset(376, 855),
      ]) {
        final anchor = Rect.fromCenter(center: pointer, width: 70, height: 48);
        await tester.pumpWidget(
          host((_) {}, pointerAnchor: anchor, pointer: pointer),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final menu = tester.getRect(
          find.byKey(const ValueKey('message-actions')),
        );
        final shape = find
            .ancestor(
              of: find.byIcon(Icons.keyboard_arrow_down),
              matching: find.byType(ClipPath),
            )
            .first;
        final bar = tester.getRect(shape);
        final path = tester.widget<ClipPath>(shape).clipper!.getClip(bar.size);
        final above = pointer.dy > 450;
        final tip = Offset(pointer.dx - bar.left, above ? bar.height - 4 : 4);
        expect(bar.width, 304);
        expect(above ? bar.bottom : bar.top, pointer.dy + (above ? -5 : 5));
        expect(above ? menu.bottom < bar.top : menu.top > bar.bottom, isTrue);
        expect(menu.top, greaterThanOrEqualTo(8));
        expect(menu.bottom, lessThanOrEqualTo(892));
        expect(path.contains(tip), isTrue);
        final step = Offset(pointer.dx <= 210 ? 7 : -7, above ? -13 : 13);
        expect(path.contains(tip + step), isTrue);
        expect(path.contains(tip + step * .4), isFalse);
        expect(find.text('🙏'), findsOneWidget);
        dismissActiveMessageMenu();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'mobile reaction tip survives insets and returning from the picker',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(left: 24, top: 32, right: 12);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(host((_) {}, accessible: true));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('message-actions'));
      final bounds = tester.getRect(card);
      expect(find.text('🙏'), findsNothing);
      expect(find.text('🔥'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(tester.getRect(card), bounds);
      final shape = find
          .ancestor(
            of: find.byIcon(Icons.keyboard_arrow_down),
            matching: find.byType(ClipPath),
          )
          .first;
      final bar = tester.getRect(shape);
      expect(bar.left, greaterThanOrEqualTo(32));
      expect(bar.right, lessThanOrEqualTo(300));
      final path = tester.widget<ClipPath>(shape).clipper!.getClip(bar.size);
      expect(path.contains(Offset(250 - bar.left, bar.height - 4)), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('bulk selection menu returns selected-message actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MessageMenuResult? result;
    await tester.pumpWidget(
      host(
        (picked) => result = picked,
        actions: MessageActions.forSelection(
          canCopy: true,
          canForward: true,
          canRetract: true,
          canPin: true,
          canUnpin: true,
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final l = tester.element(find.text('Open')).l10n;
    expect(find.text(l.copySelectedMessages), findsOneWidget);
    expect(find.text(l.forwardSelectedMessages), findsOneWidget);
    expect(find.text(l.pinSelectedMessages), findsOneWidget);
    expect(find.text(l.unpinSelectedMessages), findsOneWidget);
    expect(find.text(l.retractSelectedMessages), findsOneWidget);
    expect(find.text(l.clearSelection), findsOneWidget);
    expect(find.text(l.reply), findsNothing);
    expect(find.text('👍'), findsNothing);
    await tester.tap(find.text(l.clearSelection));
    await tester.pumpAndSettle();
    expect(result, isA<MessageMenuAction>());
    expect((result! as MessageMenuAction).action, MessageAction.clearSelection);
  });

  testWidgets('selection target menu offers Select and Select up to message', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MessageMenuResult? result;
    await tester.pumpWidget(
      host(
        (picked) => result = picked,
        actions: MessageActions.forSelectionTarget(canSelectUpTo: true),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final l = tester.element(find.text('Open')).l10n;
    expect(find.text(l.select), findsOneWidget);
    expect(find.text(l.selectUpToMessage), findsOneWidget);
    expect(find.text(l.copyText), findsNothing);
    await tester.tap(find.text(l.selectUpToMessage));
    await tester.pumpAndSettle();
    expect(result, isA<MessageMenuAction>());
    expect((result! as MessageMenuAction).action, MessageAction.selectUpTo);
  });

  testWidgets('the list returns the chosen action', (tester) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    MessageMenuResult? result;
    await tester.pumpWidget(host((picked) => result = picked));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('复制文本'));
    await tester.pumpAndSettle();

    expect(result, isA<MessageMenuAction>());
    expect((result! as MessageMenuAction).action, MessageAction.copy);
  });

  testWidgets('the arrow opens a large colour picker with a category bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host((_) {}));
    await openPicker(tester);

    // The picker replaces the commands rather than appending a row to them.
    expect(find.text('回复'), findsNothing);
    expect(find.text('复制文本'), findsNothing);
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    expect(find.text('笑脸和人物'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    // Seven large emoji per row, with a visible scrollbar so the rest of the
    // category is obviously reachable.
    final grid = tester.widget<GridView>(find.byType(GridView));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 7);
    expect(
      tester.widget<Scrollbar>(find.byType(Scrollbar)).thumbVisibility,
      isTrue,
    );

    // The glyph itself asks for the colour emoji family, not the system's
    // monochrome symbol fallback.
    final glyph = tester.widget<Text>(find.text('😀'));
    expect(glyph.style?.fontFamily, 'Noto Color Emoji');
    expect(glyph.style?.fontSize, 30);

    // Category tabs switch the title and the grid.
    await tester.tap(find.byTooltip('动物和自然'));
    await tester.pumpAndSettle();
    expect(find.text('动物和自然'), findsOneWidget);
    expect(find.text('🦄'), findsOneWidget);

    await tester.tap(find.byTooltip('食物和饮料'));
    await tester.pumpAndSettle();
    expect(find.text('食物和饮料'), findsOneWidget);
    expect(find.text('🦄'), findsNothing);
  });

  testWidgets('picking from the picker is marked as a promotion', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    MessageMenuResult? result;
    await tester.pumpWidget(host((picked) => result = picked));
    await openPicker(tester);

    await tester.tap(find.byTooltip('动物和自然'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('🦄'));
    await tester.pumpAndSettle();

    expect(result, isA<MessageMenuReaction>());
    expect((result! as MessageMenuReaction).emoji, '🦄');
    expect((result! as MessageMenuReaction).fromMore, isTrue);
    expect(find.byType(GridView), findsNothing);
  });

  testWidgets('the back arrow returns to the action list', (tester) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host((_) {}));
    await openPicker(tester);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(find.text('回复'), findsOneWidget);
    expect(find.byType(GridView), findsNothing);
    expect(find.text('笑脸和人物'), findsNothing);
  });

  test('body text does not use the wide emoji numerals', () {
    // Noto Color Emoji also covers ASCII digits, with advances over one em.
    // Putting it on body text turns "21:03" into "2 1 : 0 3"; only emoji-only
    // widgets may name that family.
    final style = AppThemeTokens.light().textTheme.bodyMedium!;
    expect(style.fontFamily, isNot('Noto Color Emoji'));
    expect(
      style.fontFamilyFallback ?? const <String>[],
      isNot(contains('Noto Color Emoji')),
    );
  });

  testWidgets('reply preview uses a rounded tonal card', (tester) async {
    await tester.pumpWidget(
      wrap(
        Scaffold(
          body: ReplyPreview(author: 'Bob', body: 'hello', onCancel: () {}),
        ),
      ),
    );
    final material = tester
        .widgetList<Material>(
          find.descendant(
            of: find.byType(ReplyPreview),
            matching: find.byType(Material),
          ),
        )
        .firstWhere((m) => m.borderRadius != null);
    expect(material.borderRadius, BorderRadius.circular(AppDimens.inputRadius));
  });

  testWidgets('reply preview keeps jump and cancel separate at large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.reset);
    var jumps = 0;
    var cancels = 0;
    await tester.pumpWidget(
      wrap(
        Scaffold(
          body: ReplyPreview(
            author: 'A long name with emoji 🌊',
            body: '> Earlier quote\n\nLatest response',
            onTap: () => jumps++,
            onCancel: () => cancels++,
          ),
        ),
        accessible: true,
      ),
    );
    expect(find.textContaining('Earlier quote'), findsNothing);
    await tester.tap(find.text('Latest response'));
    expect(jumps, 1);
    expect(cancels, 0);
    final l10n = tester.element(find.byType(ReplyPreview)).l10n;
    await tester.tap(find.byTooltip(l10n.cancelReply));
    expect(jumps, 1);
    expect(cancels, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('escape and any outside press close the message menu', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final results = <MessageMenuResult?>[];
    await tester.pumpWidget(host(results.add));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('回复'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('回复'), findsNothing);
    expect(results, [null]);

    results.clear();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    // The press lands on the message bubble area, which still closes the menu.
    await tester.tapAt(const Offset(410, 410));
    await tester.pumpAndSettle();
    expect(find.text('回复'), findsNothing);
    expect(results, [null]);
  });

  testWidgets('large dark menus open and dismiss with reduced motion', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [390.0, 1280.0]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpWidget(host((_) {}, accessible: true));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('message-actions'));
      expect(card, findsOneWidget);
      expect(tester.getRect(card).left, greaterThanOrEqualTo(0));
      expect(tester.getRect(card).right, lessThanOrEqualTo(width));
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(tester.takeException(), isNull);
    }
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('desktop message menu shadows each card', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host((_) {}));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<PanelMenuReveal>(find.byType(PanelMenuReveal)).shadow,
      isFalse,
    );
    expect(
      tester
          .widget<AppMenuCard>(find.byKey(const ValueKey('message-actions')))
          .shadow,
      isTrue,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('message-actions')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              ((widget.decoration as BoxDecoration).boxShadow?.isNotEmpty ??
                  false),
        ),
      ),
      findsOneWidget,
    );
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('a landscape keyboard leaves the entire menu scrollable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(610, 320);
    tester.view.viewInsets = const FakeViewPadding(bottom: 218);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host((_) {}, accessible: true));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      find.byIcon(Icons.keyboard_arrow_down).hitTestable(),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('撤回'));
    await tester.pumpAndSettle();
    expect(find.text('撤回').hitTestable(), findsOneWidget);
    dismissActiveMessageMenu();
    await tester.pumpAndSettle();
  });

  testWidgets('keyboard selection follows the focused row in a short menu', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 420);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host((_) {}));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.text('撤回').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('回复').hitTestable(), findsOneWidget);
    dismissActiveMessageMenu();
    await tester.pumpAndSettle();
  });

  testWidgets('arrow keys select and enter activates a menu action', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MessageMenuResult? result;
    await tester.pumpWidget(host((picked) => result = picked));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(result, isA<MessageMenuAction>());
    expect((result! as MessageMenuAction).action, MessageAction.reply);
  });
}
