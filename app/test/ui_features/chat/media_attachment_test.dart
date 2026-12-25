// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/video_cover.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/media_attachment.dart';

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

  testWidgets('remote video stays a download until a local file is available', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = (File('${dir.path}/clip.mp4')..createSync()).path;
    Widget attachment(String localPath) => ProviderScope(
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
              mediaName: 'clip.mp4',
              mediaUrl: 'https://example.org/clip.mp4',
              localPath: localPath,
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(attachment(''));
    expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
    expect(find.byType(VideoPreview), findsNothing);
    final frame = (await tester.runAsync(createTestImage))!;
    final cover = VideoCover(path, 'video/mp4');
    imageCache.putIfAbsent(
      cover,
      () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: frame))),
    );
    await tester.pumpWidget(attachment(path));
    await tester.pumpAndSettle();
    expect(tester.widget<VideoPreview>(find.byType(VideoPreview)).cover, cover);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    await tester.pumpWidget(attachment(''));
    expect(find.byType(VideoPreview), findsNothing);
  });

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
                child: VideoPreview(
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
            tester.element(find.byType(VideoPreview)),
            onError: (_, _) {},
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(RawImage),
          available ? findsOneWidget : findsNothing,
        );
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
