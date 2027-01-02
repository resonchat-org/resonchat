// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Receipt ticks. Outgoing only: a clock while queued or still in flight,
// one tick once the stanza is on the socket, two on delivery. Read is the ring.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/media/media_attachment.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/chat/message/read_ring.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_message_view.dart';

/// The mapping as the bubble applies it.
IconData? ticksForStatus(int status) => receiptTicks(
  mine: true,
  failed: status == MessageSendStatus.sendFailed,
  pending: MessageSendStatus.isPending(status),
  delivered:
      status == MessageSendStatus.sendReceived ||
      status == MessageSendStatus.sendDisplayed,
  sent: status == MessageSendStatus.send,
);

void main() {
  testWidgets(
    'narrow selected bubble fits the avatar, read ring and security label at 260%',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 860);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 860),
              textScaler: TextScaler.linear(2.6),
            ),
            child: Scaffold(
              body: MessageBubble(
                text: 'Hello',
                time: DateTime(2026, 1, 1, 12, 34),
                side: BubbleSide.outgoing,
                mine: true,
                reserveAvatarGutter: true,
                selectionMode: true,
                selected: true,
                readFraction: 0,
                sendStatus: MessageSendStatus.sendReceived,
                encMode: const MessageSecurity.encrypted(
                  EncryptionScheme.omemo,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ReadRing), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.text('12:34'), findsOneWidget);
      expect(
        tester.getSize(find.byIcon(Icons.lock_outline)),
        const Size.square(12),
      );
      expect(tester.getRect(find.text('OM')).right, lessThanOrEqualTo(320));
      expect(
        tester.getCenter(find.text('OM')).dy,
        closeTo(tester.getCenter(find.text('12:34')).dy, 0.5),
      );
    },
  );

  testWidgets(
    'only unframed metadata has an opaque surface over opposite wallpapers and selection',
    (tester) async {
      const url = 'https://example.org/clip.mp4';
      const security = MessageSecurity.encrypted(EncryptionScheme.megolm);
      for (final theme in [AppThemeTokens.light(), AppThemeTokens.dark()]) {
        final wallpaper = theme.brightness == Brightness.light
            ? Colors.black
            : Colors.white;
        for (final sticker in [false, true]) {
          for (final selected in [false, true]) {
            final message = ChatMessage(
              id: 'media',
              conversationId: 'chat',
              sender: 'sender',
              body: url,
              timestamp: DateTime(2026, 1, 1, 12, 34),
              security: security,
              incoming: false,
              sendStatus: MessageSendStatus.sendFailed,
              mediaName: sticker
                  ? const StickerMessageMeta(description: 'Cat').encode()
                  : '',
              mediaUrl: url,
            );
            await tester.pumpWidget(
              ProviderScope(
                child: MaterialApp(
                  theme: theme,
                  themeAnimationDuration: Duration.zero,
                  localizationsDelegates:
                      AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: Scaffold(
                    backgroundColor: wallpaper,
                    body: MessageBubble(
                      text: message.body,
                      message: message,
                      time: message.timestamp,
                      side: BubbleSide.outgoing,
                      mine: true,
                      encMode: security,
                      sendStatus: MessageSendStatus.sendFailed,
                      selectionMode: selected,
                      selected: selected,
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final time = find.text('12:34');
            final capsule = find
                .ancestor(of: time, matching: find.byType(DecoratedBox))
                .first;
            final decoration =
                tester.widget<DecoratedBox>(capsule).decoration
                    as BoxDecoration;
            final colors = BubbleColors.message(
              theme.colorScheme,
              mine: true,
              mentionsMe: false,
            ).unframed;
            expect(decoration.color, colors.background);
            expect(decoration.color!.a, 1);
            expect(tester.widget<Text>(time).style?.color, colors.bubbleStamp);
            expect(
              tester.widget<Icon>(find.byIcon(Icons.error_outline)).color,
              colors.bubbleStamp,
            );
            expect(
              tester.widget<Icon>(find.byIcon(Icons.lock_outline)).color,
              colors.bubbleStamp,
            );
            expect(
              find.descendant(of: capsule, matching: find.text('OLM')),
              findsOneWidget,
            );
            final media = find.byType(
              sticker ? StickerMessageView : MediaAttachment,
            );
            expect(media, findsOneWidget);
            expect(find.descendant(of: capsule, matching: media), findsNothing);
            expect(
              tester.getRect(capsule).top,
              greaterThanOrEqualTo(tester.getRect(media).bottom),
            );
          }
        }
      }
    },
  );

  testWidgets(
    'bubble link, mention, edited and error styles use the final surface',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      for (final theme in [AppThemeTokens.light(), AppThemeTokens.dark()]) {
        for (final (width, scale) in [
          (320.0, 2.0),
          (320.0, 2.6),
          (1024.0, 2.0),
        ]) {
          tester.view.physicalSize = Size(width, 860);
          for (final mine in [false, true]) {
            final colors = BubbleColors.message(
              theme.colorScheme,
              mine: mine,
              mentionsMe: true,
            );
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                themeAnimationDuration: Duration.zero,
                locale: const Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: Builder(
                    builder: (context) => MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(textScaler: TextScaler.linear(scale)),
                      child: MessageBubble(
                        text: 'Alice https://example.org',
                        time: DateTime(2026, 1, 1, 12, 34),
                        side: mine ? BubbleSide.outgoing : BubbleSide.incoming,
                        mine: mine,
                        encMode: const MessageSecurity.encrypted(
                          EncryptionScheme.pqOmemo,
                        ),
                        edited: true,
                        mentionsMe: true,
                        highlightNicks: const ['Alice'],
                        sendStatus: mine
                            ? MessageSendStatus.sendFailed
                            : MessageSendStatus.received,
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final message = tester.widget<LinkifiedText>(
              find.byType(LinkifiedText),
            );
            expect(message.style.color, colors.bubbleBody);
            expect(message.linkStyle?.color, colors.bubbleLink);
            expect(message.linkStyle?.decoration, TextDecoration.underline);
            expect(message.mentionStyle?.fontWeight, FontWeight.w700);
            expect(message.mentionStyle?.color, colors.bubbleLink);
            expect(
              tester.widget<Text>(find.text('PQ')).style?.color,
              colors.bubbleStamp,
            );
            expect(
              tester.widget<Icon>(find.byIcon(Icons.lock)).color,
              colors.bubbleStamp,
            );
            expect(colors.bubbleStamp, isNot(colors.bubbleBody));
            final edited = tester
                .element(find.byType(MessageBubble))
                .l10n
                .edited;
            expect(
              tester.widget<Text>(find.text(edited)).style?.color,
              colors.bubbleStamp,
            );
            expect(
              tester.widget<Text>(find.text('12:34')).style?.color,
              colors.bubbleStamp,
            );
            if (mine) {
              expect(
                tester.widget<Icon>(find.byIcon(Icons.error_outline)).color,
                colors.bubbleStamp,
              );
            }
          }
        }
      }
    },
  );

  test('incoming messages carry no ticks at all', () {
    expect(
      receiptTicks(
        mine: false,
        failed: false,
        pending: false,
        delivered: true,
        sent: true,
      ),
      isNull,
    );
  });

  test('queued locally is a clock, not a tick', () {
    expect(ticksForStatus(MessageSendStatus.waiting), Icons.schedule);
    expect(ticksForStatus(MessageSendStatus.unsend), Icons.schedule);
  });

  test('on the socket with no receipt is one tick', () {
    expect(ticksForStatus(MessageSendStatus.send), Icons.done);
  });

  test('delivery and a later read marker are both two ticks', () {
    expect(ticksForStatus(MessageSendStatus.sendReceived), Icons.done_all);
    expect(ticksForStatus(MessageSendStatus.sendDisplayed), Icons.done_all);
  });

  test('failure outranks everything else', () {
    expect(
      receiptTicks(
        mine: true,
        failed: true,
        pending: true,
        delivered: true,
        sent: true,
      ),
      Icons.error_outline,
    );
  });

  test('send is neither pending nor delivered', () {
    expect(MessageSendStatus.isPending(MessageSendStatus.send), isFalse);
    expect(MessageSendStatus.isDelivered(MessageSendStatus.send), isFalse);
  });

  testWidgets(
    'pending clock stays legible with reduced motion and aligns with the sent tick',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final (theme, width) in [
        (AppThemeTokens.light(), 320.0),
        (AppThemeTokens.dark(), 1024.0),
      ]) {
        tester.view.physicalSize = Size(width, 860);
        Future<void> show(int status, {bool reduceMotion = false}) =>
            tester.pumpWidget(
              MaterialApp(
                theme: theme,
                themeAnimationDuration: Duration.zero,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 860),
                    textScaler: const TextScaler.linear(1.3),
                    disableAnimations: reduceMotion,
                  ),
                  child: Scaffold(
                    body: MessageBubble(
                      text: 'Hello',
                      time: DateTime(2026, 1, 1, 12, 34),
                      side: BubbleSide.outgoing,
                      mine: true,
                      sendStatus: status,
                    ),
                  ),
                ),
              ),
            );

        await show(MessageSendStatus.waiting);
        final l10n = tester.element(find.byType(MessageBubble)).l10n;
        final pending = find.bySemanticsLabel(RegExp(l10n.deliveryPending));
        expect(pending, findsOneWidget);
        final clock = find.byWidgetPredicate(
          (w) => w is CustomPaint && w.size == const Size.square(14),
        );
        final slot = tester.getRect(clock);
        final ink = tester.widget<Text>(find.text('12:34')).style!.color!;
        Rect handBounds() {
          late Rect bounds;
          expect(
            clock,
            paints
              ..circle(color: ink, style: PaintingStyle.stroke)
              ..something((method, args) {
                if (method != #drawPath) return false;
                bounds = (args.first as Path).getBounds();
                return true;
              }),
          );
          return bounds;
        }

        final initial = handBounds();
        expect(initial.left, lessThan(slot.width / 2));
        expect(initial.right, greaterThan(slot.width / 2));
        await tester.pump(const Duration(seconds: 1));
        expect(handBounds(), isNot(initial));

        await show(MessageSendStatus.unsend, reduceMotion: true);
        await tester.pump();
        expect(handBounds(), initial);
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(pending, findsOneWidget);

        await show(MessageSendStatus.unsend);
        await tester.pump(const Duration(seconds: 1));
        expect(handBounds(), isNot(initial));
        await show(MessageSendStatus.send);
        expect(pending, findsNothing);
        expect(
          find.bySemanticsLabel(RegExp(l10n.deliverySent)),
          findsOneWidget,
        );
        expect(tester.getRect(find.byIcon(Icons.done)), slot);
      }
    },
  );
}
