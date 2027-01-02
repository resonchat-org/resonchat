// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/video_cover.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/media/media_attachment.dart';
import 'package:resonchat/ui_features/chat/media/upload_progress.dart';
import 'package:resonchat/ui_features/chat/media/voice_playback.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_message_view.dart';

import 'voice_playback_test.dart' show FakeVoiceBackend;

void main() {
  test('video inference respects explicit audio and opaque cache names', () {
    expect(attachmentMimeType('VIDEO/MP4; codecs=avc1', 'file'), 'video/mp4');
    expect(
      attachmentMimeType(
        'application/octet-stream',
        'movie.mp4',
        fallback: 'cache',
      ),
      'video/mp4',
    );
    expect(
      attachmentMimeType('', '', fallback: '123_movie.webm'),
      'video/webm',
    );
    expect(attachmentMimeType('audio/mp4', 'recording.mp4'), 'audio/mp4');
  });

  test('only infer audio for recorder WebM files without a declared type', () {
    const clip = 'voice_1767225600000.webm';
    expect(attachmentMimeType('application/octet-stream', clip), 'audio/webm');
    expect(attachmentMimeType('video/webm', clip), 'video/webm');
    expect(attachmentMimeType('', 'voice_mix.webm'), 'video/webm');
  });

  testWidgets('only remote media show a download row with a filename', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = (File('${dir.path}/clip.mp4')..createSync()).path;
    Widget attachment(String localPath, [String name = 'clip.mp4']) =>
        ProviderScope(
          child: MaterialApp(
            theme: AppThemeTokens.light(),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: MediaAttachment(
                autoDownload: false,
                message: ChatMessage(
                  id: 'video',
                  conversationId: 'chat',
                  body: '',
                  sender: 'sender',
                  timestamp: DateTime(2026),
                  security: const MessageSecurity.plaintext(),
                  incoming: true,
                  sendStatus: 3,
                  mediaName: name,
                  mediaUrl: 'https://example.org/$name',
                  localPath: localPath,
                ),
              ),
            ),
          ),
        );
    await tester.pumpWidget(attachment(''));
    expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
    expect(find.byType(MediaPreview), findsNothing);
    final frame = (await tester.runAsync(createTestImage))!;
    final cover = VideoCover(path, 'video/mp4', const Size(1200, 1008));
    imageCache.putIfAbsent(
      cover,
      () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: frame))),
    );
    await tester.pumpWidget(attachment(path));
    await tester.pumpAndSettle();
    expect(tester.widget<MediaPreview>(find.byType(MediaPreview)).cover, cover);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    await tester.pumpWidget(attachment(''));
    expect(find.byType(MediaPreview), findsNothing);
    final photo = (File('${dir.path}/photo.jpg')..createSync()).path;
    await tester.pumpWidget(attachment(photo, 'photo.jpg'));
    expect(find.byType(MediaPreview), findsOneWidget);
    expect(find.text('photo.jpg'), findsNothing);
  });

  for (final (name, voice) in [
    ('report.pdf', false),
    ('voice_mix.m4a', false),
    ('voice_1767225600000.m4a', true),
  ]) {
    testWidgets(
      'upload stays inside the bubble clear of content and receipts: $name',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final dir = Directory.systemTemp.createTempSync();
        addTearDown(() => dir.deleteSync(recursive: true));
        final message = ChatMessage(
          id: 'file',
          eventId: 'upload',
          conversationId: 'chat',
          sender: 'me',
          body: name,
          timestamp: DateTime(2026, 1, 1, 12, 34),
          security: const MessageSecurity.encrypted(EncryptionScheme.omemo),
          incoming: false,
          sendStatus: MessageSendStatus.waiting,
          mediaName: name,
          localPath: (File('${dir.path}/$name')..createSync()).path,
        );
        for (final (theme, width) in [
          (AppThemeTokens.light(), 320.0),
          (AppThemeTokens.dark(), 1024.0),
        ]) {
          tester.view.physicalSize = Size(width, 720);
          final compact = width == 320;
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey(width),
              overrides: [
                voicePlaybackControllerProvider.overrideWith(
                  (_) => VoicePlaybackController(backend: FakeVoiceBackend()),
                ),
              ],
              child: MaterialApp(
                theme: theme,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: tester.view.physicalSize,
                    textScaler: const TextScaler.linear(1.3),
                    disableAnimations: compact,
                  ),
                  child: Scaffold(
                    body: MessageBubble(
                      message: message,
                      text: message.body,
                      time: message.timestamp,
                      sendStatus: message.sendStatus,
                      side: BubbleSide.outgoing,
                      reserveAvatarGutter: true,
                      encMode: message.security,
                    ),
                  ),
                ),
              ),
            ),
          );
          final attachment = find.byType(MediaAttachment);
          final context = tester.element(attachment);
          final progress = ProviderScope.containerOf(context)
              .read(fileUploadProgressProvider(('chat', 'upload')).notifier);
          final colors = BubbleColors.message(
            theme.colorScheme,
            mine: true,
            mentionsMe: false,
          );
          final bubble = find
              .ancestor(of: attachment, matching: find.byType(CustomPaint))
              .first;
          final bar = find.byType(LinearProgressIndicator);
          final time = find.text('12:34');
          progress.state = FileUploadProgress(sent: 7, total: 100);
          await tester.pump();
          void expectRoundedBubble() {
            expect(
              bubble,
              paints..rrect(
                color: colors.background,
                rrect: RRect.fromRectAndRadius(
                  Offset.zero & tester.getSize(bubble),
                  const Radius.circular(AppDimens.bubbleRadius),
                ),
              ),
            );
          }

          expectRoundedBubble();
          final track = tester.getRect(bar);
          final stamp = tester.getRect(time);
          expect(track.width, greaterThan(0));
          expect(track.center.dy, closeTo(stamp.center.dy, 0.5));
          expect(
            tester.widget<LinearProgressIndicator>(bar).semanticsLabel,
            context.l10n.uploadingAttachment,
          );
          expect(
            tester.widget<LinearProgressIndicator>(bar).color,
            colors.bubbleLink,
          );
          expect(
            tester.getRect(find.textContaining('7%')).right,
            lessThan(stamp.left),
          );
          if (voice) {
            expect(tester.getRect(find.text('1x')).bottom, lessThan(track.top));
            await tester.tap(find.text('1x'));
            await tester.pump();
            expect(find.text('1.5x'), findsOneWidget);
          } else {
            expect(tester.getRect(find.text(name)).bottom, lessThan(track.top));
            expect(find.text(context.l10n.tapToOpen), findsNothing);
          }
          progress.state = FileUploadProgress(sent: 100, total: 100);
          await tester.pump();
          if (!compact) await tester.pump(const Duration(milliseconds: 300));
          expect(tester.widget<LinearProgressIndicator>(bar).value, 1);
          expect(find.text('100%'), findsOneWidget);
          expect(tester.getRect(bar), track);
          expect(tester.getRect(time), stamp);
          progress.state = null;
          await tester.pump();
          expect(bar, findsNothing);
          expectRoundedBubble();
          if (!voice) expect(find.text(context.l10n.tapToOpen), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  for (final outgoing in [false, true]) {
    testWidgets(
      'stickers stay flush while file documents use framed bubbles, outgoing=$outgoing',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(outgoing ? 1000 : 320, 700);
        addTearDown(tester.view.reset);
        const avatar = ValueKey('avatar');
        const url = 'https://example.org/file.pdf';
        Future<void> show({
          bool sticker = false,
          String? sender,
          String text = url,
          String link = url,
          String reply = '',
        }) async {
          final message = ChatMessage(
            id: 'file',
            conversationId: 'chat',
            sender: 'sender',
            body: text,
            timestamp: DateTime(2026),
            security: const MessageSecurity.plaintext(),
            incoming: !outgoing,
            sendStatus: 3,
            mediaName: sticker
                ? const StickerMessageMeta(description: 'Cat').encode()
                : '',
            mediaUrl: link,
          );
          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                theme: outgoing
                    ? AppThemeTokens.dark()
                    : AppThemeTokens.light(),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: tester.view.physicalSize,
                    textScaler: const TextScaler.linear(1.3),
                    disableAnimations: true,
                  ),
                  child: Scaffold(
                    body: MessageBubble(
                      message: message,
                      text: message.body,
                      time: message.timestamp,
                      senderName: sender,
                      side: outgoing
                          ? BubbleSide.outgoing
                          : BubbleSide.incoming,
                      leadingAvatar: const SizedBox.square(
                        key: avatar,
                        dimension: 36,
                      ),
                      replyTo: reply,
                      replyBody: reply,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        for (final sticker in [false, true]) {
          await show(sticker: sticker);
          final content = find.byType(
            sticker ? StickerMessageView : MediaAttachment,
          );
          final rect = tester.getRect(content);
          final photo = tester.getRect(find.byKey(avatar));
          final paint = find
              .ancestor(of: content, matching: find.byType(CustomPaint))
              .first;
          if (sticker) {
            expect(rect.top, photo.top);
            expect(
              outgoing ? photo.left - rect.right : rect.left - photo.right,
              6,
            );
            expect(tester.widget<CustomPaint>(paint).painter, isNull);
          } else {
            expect(tester.widget<CustomPaint>(paint).painter, isNotNull);
            final scheme = Theme.of(tester.element(content)).colorScheme;
            final fileIcon = find.descendant(
              of: content,
              matching: find.byIcon(Icons.insert_drive_file_outlined),
            );
            expect(fileIcon, findsOneWidget);
            expect(tester.widget<Icon>(fileIcon).color, scheme.onPrimary);
            final badges = tester.widgetList<DecoratedBox>(
              find.descendant(of: content, matching: find.byType(DecoratedBox)),
            );
            expect(
              badges.any((badge) {
                final decoration = badge.decoration;
                return decoration is BoxDecoration &&
                    decoration.shape == BoxShape.circle &&
                    decoration.color == scheme.primary;
              }),
              isTrue,
            );
            expect(
              find.descendant(of: content, matching: find.text('00:00')),
              findsOneWidget,
            );
            final time = tester.getRect(
              find.descendant(of: content, matching: find.text('00:00')),
            );
            expect(time.center.dy, greaterThan(rect.center.dy));
            expect(time.right, greaterThan(rect.center.dx));
            expect(time.bottom, greaterThan(rect.bottom - 8));
            final ink = tester.widget<InkWell>(
              find
                  .descendant(of: content, matching: find.byType(InkWell))
                  .first,
            );
            expect(ink.hoverColor, Colors.transparent);
          }
        }
        if (!outgoing) {
          await show(sticker: true, sender: 'Alice');
          final label = find
              .ancestor(
                of: find.text('Alice'),
                matching: find.byType(DecoratedBox),
              )
              .first;
          final decoration =
              tester.widget<DecoratedBox>(label).decoration as BoxDecoration;
          expect(decoration.color?.a, 1);
          final sticker = tester.getRect(find.byType(StickerMessageView));
          expect(tester.getRect(label).left, sticker.left);
          expect(tester.getRect(label).bottom, lessThan(sticker.top));
          expect(sticker.left - tester.getRect(find.byKey(avatar)).right, 6);
        }
        await show(text: '$url\nCaption');
        expect(find.text('Caption', findRichText: true), findsOneWidget);
        expect(
          tester.getTopLeft(find.byType(MediaAttachment)).dy,
          greaterThan(tester.getTopLeft(find.byKey(avatar)).dy),
        );
        await show(reply: 'quoted');
        expect(find.text('quoted', findRichText: true), findsOneWidget);
        const page = 'https://example.org/news';
        await show(text: page, link: page);
        expect(find.byType(MediaAttachment), findsNothing);
        expect(
          tester.widget<LinkifiedText>(find.byType(LinkifiedText)).text,
          page,
        );
      },
    );
  }

  testWidgets(
    'video follows the chat pane when resized and hides the filename body',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = (File('${dir.path}/movie.mp4')..createSync()).path;
      final frame = (await tester.runAsync(
        () => createTestImage(width: 900, height: 600),
      ))!;
      const small = Size.square(912);
      const large = Size(1200, 1008);
      final replacement = Completer<ImageInfo>();
      imageCache.putIfAbsent(
        VideoCover(path, 'video/mp4', small),
        () =>
            OneFrameImageStreamCompleter(Future.value(ImageInfo(image: frame))),
      );
      imageCache.putIfAbsent(
        VideoCover(path, 'video/mp4', large),
        () => OneFrameImageStreamCompleter(replacement.future),
      );
      final message = ChatMessage(
        id: 'movie',
        conversationId: 'room',
        sender: 'sender',
        timestamp: DateTime(2026),
        body: 'movie.mp4',
        mediaUrl: 'https://example.org/movie.mp4?token=private',
        localPath: path,
        mediaMime: 'video/mp4',
        security: const MessageSecurity.plaintext(),
        incoming: true,
        sendStatus: 3,
      );
      Future<Size> resize(double width) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppThemeTokens.light(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: SizedBox(
                  width: width,
                  child: MessageBubble(
                    message: message,
                    time: message.timestamp,
                    text: message.body,
                    side: BubbleSide.incoming,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('movie.mp4', findRichText: true), findsNothing);
        expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
        expect(tester.takeException(), isNull);
        final actual =
            tester.widget<MediaPreview>(find.byType(MediaPreview)).cover!
                as VideoCover;
        expect(actual.pixels, width == 320 ? small : large);
        return tester.getSize(find.byType(RawImage));
      }

      final narrow = await resize(320);
      final wide = await resize(750);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      replacement.complete(ImageInfo(image: frame.clone()));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(RawImage)), wide);
      expect(narrow.width, closeTo(320 - 16, .01));
      expect(narrow.width, lessThan(wide.width));
      expect(wide.width, lessThanOrEqualTo(400));
      expect(wide.aspectRatio, closeTo(1.5, .01));
      expect(narrow.aspectRatio, closeTo(1.5, .01));
    },
  );

  for (final video in [false, true]) {
    testWidgets(
      'portrait preview fits its bubble and hover preserves layout, video=$video',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(video ? 1200 : 360, 700);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final cover = MemoryImage(Uint8List(1));
        final frame = (await tester.runAsync(
          () => createTestImage(width: 450, height: 900),
        ))!;
        imageCache.putIfAbsent(
          cover,
          () => OneFrameImageStreamCompleter(
            Future.value(ImageInfo(image: frame)),
          ),
        );
        var taps = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: video ? AppThemeTokens.dark() : AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: IntrinsicWidth(
                  child: MediaPreview(
                    video: video,
                    cover: cover,
                    name: 'portrait',
                    heroTag: video ? null : 'photo',
                    onOpen: () => taps++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final preview = find.byType(MediaPreview);
        final before = tester.getRect(preview);
        expect(before.height, lessThanOrEqualTo(392.01));
        expect(before.width / before.height, closeTo(.5, .01));
        expect(find.text('portrait'), findsNothing);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer();
        addTearDown(mouse.removePointer);
        await mouse.moveTo(before.center);
        await tester.pumpAndSettle();
        expect(taps, 0);
        final label = find.text('portrait');
        expect(label, findsOneWidget);
        final hint = TooltipTheme.of(tester.element(label));
        expect(tester.widget<Text>(label).style!.color, hint.textStyle!.color);
        final strip = find
            .ancestor(of: label, matching: find.byType(ColoredBox))
            .first;
        expect(
          tester.widget<ColoredBox>(strip).color,
          (hint.decoration! as BoxDecoration).color,
        );
        expect(tester.getRect(strip).bottomLeft, before.bottomLeft);
        expect(tester.getRect(strip).bottomRight, before.bottomRight);
        expect(tester.getRect(preview), before);
        expect(
          tester.getBottomLeft(find.text('portrait')).dy,
          lessThanOrEqualTo(before.bottom),
        );
        await tester.tapAt(tester.getCenter(find.text('portrait')));
        expect(taps, 1);
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(find.text('portrait'), findsNothing);
        expect(tester.getRect(preview), before);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final available in [true, false]) {
    testWidgets(
      'video opens externally from cover or fallback, frame=$available',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(available ? 320 : 1200, 700);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        var opened = 0;
        final cover = MemoryImage(
          available
              ? img.encodeJpg(img.Image(width: 64, height: 36))
              : Uint8List(0),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: available ? AppThemeTokens.light() : AppThemeTokens.dark(),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: MediaPreview(
                  video: true,
                  cover: cover,
                  name: 'clip.mp4',
                  onOpen: () => opened++,
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => precacheImage(
            cover,
            tester.element(find.byType(MediaPreview)),
            onError: (_, _) {},
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(RawImage),
          available ? findsOneWidget : findsNothing,
        );
        expect(find.text('clip.mp4'), findsNothing);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer();
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(find.byType(MediaPreview)));
        await tester.pumpAndSettle();
        expect(find.text('clip.mp4'), findsOneWidget);
        expect(opened, 0);
        await tester.tapAt(
          tester.getCenter(find.byIcon(Icons.play_arrow_rounded)),
        );
        expect(opened, 1);
        await tester.tapAt(tester.getCenter(find.text('clip.mp4')));
        expect(opened, 2);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
