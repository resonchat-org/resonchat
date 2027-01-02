// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The menu is anchored to the bubble, not to the full-width row. A row anchor
// puts the card in the middle of the pane, far from a right-hand message.
// Opening the palette also replaces the action list instead of appending to it.

import 'package:flutter/gestures.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/actions/message_actions.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/chat/message/reply_quote.dart';

MessageActions actions() => MessageActions.for_(
  mine: true,
  retracted: false,
  decrypted: true,
  addressable: true,
  pinned: false,
);

Widget app({bool incoming = false}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  home: Builder(
    builder: (context) => Scaffold(
      body: SafeArea(
        child: Column(
          mainAxisAlignment: incoming
              ? MainAxisAlignment.start
              : MainAxisAlignment.end,
          children: [
            MessageBubble(
              text: 'Right-click this message',
              time: DateTime(2026, 10, 24, 9, 40),
              side: incoming ? BubbleSide.incoming : BubbleSide.outgoing,
              mine: !incoming,
              onMenu: (anchor, {pointer}) => showMessageMenu(
                context,
                actions: actions(),
                anchor: anchor,
                pointer: pointer,
              ),
            ),
            const SizedBox(height: 120),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'desktop long press on an incoming message points up to the press',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app(incoming: true));
      final press =
          tester.getRect(find.text('Right-click this message')).centerLeft +
          const Offset(24, 0);
      await tester.longPressAt(press);
      await tester.pumpAndSettle();
      final shape = find
          .ancestor(
            of: find.byIcon(Icons.keyboard_arrow_down),
            matching: find.byType(ClipPath),
          )
          .first;
      final bar = tester.getRect(shape);
      expect(bar.top, closeTo(press.dy + 5, .01));
      final path = tester.widget<ClipPath>(shape).clipper!.getClip(bar.size);
      expect(path.contains(Offset(press.dx - bar.left, 4)), isTrue);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('message-actions'))).dy,
        greaterThan(bar.bottom),
      );
      dismissActiveMessageMenu();
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'tapping the top of a low message keeps the reaction tail on its row',
    (tester) async {
      tester.view.physicalSize = const Size(540, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app());
      final text = tester.getRect(find.text('Right-click this message'));
      Rect? firstCard;
      for (final offset in [0.0, 50.0]) {
        final tap = text.centerRight - Offset(12 + offset, 0);
        await tester.tapAt(tap);
        await tester.pumpAndSettle();
        final card = tester.getRect(
          find.byKey(const ValueKey('message-actions')),
        );
        final bar = find
            .ancestor(
              of: find.byIcon(Icons.keyboard_arrow_down),
              matching: find.byType(ClipPath),
            )
            .first;
        final rect = tester.getRect(bar);
        expect(rect.right, closeTo(tap.dx + 22, 0.01));
        expect(card.bottom, lessThan(rect.top));
        expect(rect.bottom, closeTo(tap.dy - 5, .01));
        expect(
          tester
              .widget<ClipPath>(bar)
              .clipper!
              .getClip(rect.size)
              .contains(Offset(tap.dx - rect.left, rect.height - 4)),
          isTrue,
        );
        firstCard ??= card;
        expect(firstCard.left - card.left, closeTo(offset, 0.01));
        if (offset == 0) {
          await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
          await tester.pumpAndSettle();
          expect(
            tester.getSize(find.byKey(const ValueKey('emoji-picker'))).height,
            440,
          );
          await tester.tap(find.byIcon(Icons.arrow_back));
          await tester.pumpAndSettle();
          expect(tester.getRect(bar), rect);
        }
        await tester.drag(find.text('回复'), const Offset(0, -350));
        await tester.pumpAndSettle();
        expect(find.text('撤回').hitTestable(), findsOneWidget);
        expect(tester.getRect(bar), rect);
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'the nickname is inside the first bubble and lines up with the avatar',
    (tester) async {
      const avatar = ValueKey('avatar');
      const text = 'First line\nSecond line\nThird line';
      final time = DateTime(2026, 10, 24);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                MessageBubble(
                  text: text,
                  time: time,
                  side: BubbleSide.incoming,
                  mine: false,
                  senderName: 'Alice',
                  leadingAvatar: const SizedBox.square(
                    key: avatar,
                    dimension: 36,
                  ),
                  reserveAvatarGutter: true,
                ),
                MessageBubble(
                  text: 'Next',
                  time: time,
                  side: BubbleSide.incoming,
                  mine: false,
                  reserveAvatarGutter: true,
                ),
              ],
            ),
          ),
        ),
      );
      expect(
        tester.getTopLeft(find.byKey(avatar)).dy,
        tester.getTopLeft(find.text('Alice')).dy,
      );
      expect(
        tester.getTopLeft(find.text(text)).dx,
        tester.getTopLeft(find.text('Next')).dx,
      );
      Rect bubbleBounds(String body) => tester.getRect(
        find
            .ancestor(of: find.text(body), matching: find.byType(CustomPaint))
            .first,
      );
      final name = tester.getRect(find.text('Alice'));
      final body = tester.getRect(find.text(text));
      expect(bubbleBounds('Alice'), bubbleBounds(text));
      expect(name.top, greaterThan(bubbleBounds(text).top));
      expect(name.left, body.left);
      expect(name.bottom, lessThan(body.top));
      expect(bubbleBounds('Next').top - bubbleBounds(text).bottom, 6);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'long names and mention icons precede the quote inside a compact bubble',
    (tester) async {
      const name = 'Alice with a very long display name and a coffee cup ☕';
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final width in [320.0, 1100.0]) {
        tester.view.physicalSize = Size(width, 700);
        await tester.pumpWidget(
          MaterialApp(
            theme: width == 320
                ? AppThemeTokens.dark()
                : AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: MessageBubble(
                text: 'OK',
                time: DateTime(2026),
                side: BubbleSide.incoming,
                senderName: name,
                mentionsMe: true,
                reserveAvatarGutter: true,
                replyTo: 'target',
                replyAuthor: 'Bob',
                replyBody: 'Hello',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final bounds = tester.getRect(
          find
              .ancestor(of: find.text('OK'), matching: find.byType(CustomPaint))
              .first,
        );
        final sender = find.text(name);
        final label = tester.getRect(sender);
        final mention = tester.getRect(find.byIcon(Icons.alternate_email));
        expect(bounds.width, lessThanOrEqualTo(320));
        expect(bounds.contains(mention.topLeft), isTrue);
        expect(mention.right, lessThan(label.left));
        expect(label.right, lessThan(bounds.right));
        expect(
          label.bottom,
          lessThan(tester.getTopLeft(find.byType(QuoteContent)).dy),
        );
        expect(tester.widget<Text>(sender).maxLines, 1);
        expect(tester.widget<Text>(sender).overflow, TextOverflow.ellipsis);
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'a long quote can widen a short answer without filling a desktop pane',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const author = 'A very long name that must leave the reply icon visible';
      const original = 'Please bring the camera to the east entrance tomorrow.';
      for (final narrow in [true, false]) {
        tester.view.physicalSize = Size(narrow ? 320 : 1100, 700);
        await tester.pumpWidget(
          MaterialApp(
            theme: narrow ? AppThemeTokens.dark() : AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaQuery(
              data: MediaQueryData(
                textScaler: TextScaler.linear(narrow ? 1.3 : 1),
              ),
              child: Scaffold(
                body: MessageBubble(
                  text: 'OK',
                  time: DateTime(2026),
                  side: narrow ? BubbleSide.outgoing : BubbleSide.incoming,
                  reserveAvatarGutter: true,
                  replyTo: 'original',
                  replyAuthor: author,
                  replyBody: '> Previous message\n\n$original',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final preview = tester.getRect(find.byType(QuoteContent));
        expect(preview.width, inInclusiveRange(210, 300));
        expect(preview.height, greaterThanOrEqualTo(kMinInteractiveDimension));
        expect(
          tester.getTopLeft(find.text('OK')).dy,
          greaterThan(preview.bottom),
        );
        expect(find.text(original), findsOneWidget);
        expect(find.textContaining('Previous message'), findsNothing);
        expect(
          tester.getRect(find.text(author)).right,
          lessThan(tester.getRect(find.byIcon(Icons.reply_rounded)).left),
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'a quoted transcript shows its label and jumps to the original message',
    (tester) async {
      var jumps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: MessageBubble(
              text: '好',
              time: DateTime(2026),
              side: BubbleSide.incoming,
              replyTo: 'original',
              replyAuthor: '小林',
              replyBody: '2026-01-02 09:15 - Alice:\n> one\n> two',
              onReplyTap: () => jumps++,
            ),
          ),
        ),
      );
      expect(find.textContaining('09:15'), findsNothing);
      await tester.tap(find.text('[聊天记录]'));
      expect(jumps, 1);
    },
  );

  testWidgets('a standalone forward keeps its own quoted text and origin tap', (
    tester,
  ) async {
    var taps = 0;
    const body = '> Original text\nForwarded answer';
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: MessageBubble(
            text: '',
            time: DateTime(2026),
            side: BubbleSide.incoming,
            forwardAuthor: 'Alice',
            forwardBody: body,
            onForwardTap: () => taps++,
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.forward_rounded), findsOneWidget);
    await tester.tap(find.text(body));
    expect(taps, 1);
  });

  testWidgets('text quotes stay readable and both card types handle taps', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.reset);
    const quote = 'Line one\nLine two\nLine three';
    var jumps = 0;
    Future<void> show(String target) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeTokens.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: MessageBubble(
              text: 'OK',
              time: DateTime(2026),
              side: BubbleSide.incoming,
              replyTo: target,
              replyBody: quote,
              onReplyTap: () => jumps++,
            ),
          ),
        ),
      );
    }

    await show('');
    final quoted = find.text(quote, findRichText: true);
    final answer = find.text('OK');
    expect(find.text(tester.element(answer).l10n.reply), findsOneWidget);
    expect(
      tester.getBottomLeft(quoted).dy,
      lessThan(tester.getTopLeft(answer).dy),
    );
    expect(tester.widget<RichText>(quoted).maxLines, isNull);
    await tester.tap(quoted);
    expect(jumps, 1);

    await show('original');
    expect(tester.widget<RichText>(quoted).maxLines, 2);
    await tester.tap(quoted);
    expect(jumps, 2);
  });

  testWidgets('the menu opens beside the bubble, not mid-pane', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app());

    await tester.tapAt(
      tester.getCenter(find.text('Right-click this message')),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();

    expect(find.text('回复'), findsOneWidget);
    final bubble = tester.getRect(find.text('Right-click this message'));
    final card = tester.getRect(find.byType(SingleChildScrollView));
    // The row spans 1200 and its centre is 600. Anchoring to it would put the
    // card ~450 from a right-hand bubble.
    expect((card.center.dx - bubble.center.dx).abs(), lessThan(300));

    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.pumpAndSettle();

    // The picker replaces the commands while it is open.
    expect(find.text('回复'), findsNothing);
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    expect(find.text('笑脸和人物'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
  });
}
