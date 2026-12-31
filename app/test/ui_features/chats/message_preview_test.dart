// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;
import 'package:moxxmpp/moxxmpp.dart' as xmpp;

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_mapper.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/message_preview.dart';

import '../../protocols/matrix/session_fixture.dart';

extension on MessagePreview {
  String label(AppLocalizations l, {bool group = false}) =>
      span(l, isGroup: group).toPlainText(includePlaceholders: false);
}

class _Room extends mx.Room {
  _Room(mx.Client client)
    : super(id: const mx.RoomId('!room:test'), client: client);
  @override
  bool get isDirectChat => false;
  @override
  mx.User unsafeGetUserFromMemoryOrFallback(mx.UserId id) =>
      throw StateError('previews must not request missing profiles');
}

void main() {
  final l = lookupAppLocalizations(const Locale('en'));
  test('own and room prefixes use a colon and a space in both locales', () {
    final zh = lookupAppLocalizations(const Locale('zh'));
    final own = messagePreview(body: 'hello', own: true, senderName: 'ignored');
    final other = messagePreview(
      body: 'hello',
      own: false,
      senderName: 'Bo 😺',
    );
    for (final locale in [l, zh]) {
      expect(own.label(locale), '${locale.you}: hello');
      expect(own.label(locale, group: true), '${locale.you}: hello');
      expect(other.label(locale), 'hello');
      expect(other.label(locale, group: true), 'Bo 😺: hello');
      expect(
        messagePreview(
          body: '',
          own: false,
          senderName: 'Bo',
          attachment: PreviewKind.video,
        ).label(locale, group: true),
        'Bo: ${locale.previewVideo}',
      );
    }
  });

  test('XMPP previews use the room nick and distinguish identical messages from different members', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const room = 'group@example.org';
    await db.conversationsDao.upsertChat(room, isGroup: true);
    for (final name in ['Alice', 'Bob/phone']) {
      await db.messagesDao.insertMessageRow(
        MessagesCompanion(
          chatJid: const Value(room),
          sender: Value('$room/$name'),
          incoming: const Value(true),
          timestamp: Value(DateTime.utc(2026)),
          body: const Value('hello'),
        ),
      );
      final preview = (await db.messagesDao.watchLastMessage(room).first)!;
      expect(preview.label(l, group: true), '$name: hello');
    }
  });

  for (final (kind, icon) in [
    (PreviewKind.image, Icons.image_outlined),
    (PreviewKind.video, Icons.videocam_outlined),
    (PreviewKind.audio, Icons.audio_file_outlined),
    (PreviewKind.file, Icons.insert_drive_file_outlined),
    (PreviewKind.sticker, Icons.sticky_note_2_outlined),
  ]) {
    test('named $kind has one leading icon and no type suffix', () {
      final preview = messagePreview(
        body: 'example',
        mediaName: 'example',
        attachment: kind,
        own: false,
      );
      final span = preview.span(l);
      final leading = span.children!.first as WidgetSpan;
      final image = (leading.child as Padding).child! as Icon;
      expect(image.icon, icon);
      expect(image.semanticLabel, isNotEmpty);
      expect(preview.label(l), 'example');
    });
  }

  for (final width in [320.0, 1200.0]) {
    testWidgets('long names keep the attachment icon visible at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 700);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final zh = lookupAppLocalizations(const Locale('zh'));
      final preview = (
        kind: PreviewKind.image,
        senderName: '',
        text: '${'long-name' * 80}.png',
        own: true,
      );
      final theme = width == 320
          ? AppThemeTokens.light()
          : AppThemeTokens.dark();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Text.rich(
              preview.span(zh, style: theme.textTheme.bodyMedium),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      );
      final icon = find.byIcon(Icons.image_outlined);
      expect(icon, findsOneWidget);
      expect(tester.getTopLeft(icon).dx, greaterThan(0));
      expect(tester.getTopRight(icon).dx, lessThan(100));
      expect(preview.label(zh), '你: ${preview.text}');
      expect(tester.takeException(), isNull);
    });
  }

  test('XMPP distinguishes explicit file transfers from plain URLs', () {
    const url = 'https://files.example.org/notes?token=hidden';
    String label(String body, {required bool oob}) {
      final event = xmpp.MessageEvent(
        xmpp.JID.fromString('alice@example.org/mobile'),
        null,
        false,
        xmpp.TypedMap<xmpp.StanzaHandlerExtension>.fromList([
          xmpp.MessageBodyData(body),
          if (oob) const xmpp.OOBData(url, null),
        ]),
        id: 'id',
        type: 'chat',
      );
      final incoming = inboundFromMessageEvent(event, roomStableIds: const {})!;
      return messagePreview(
        body: incoming.body,
        own: false,
        mediaUrl: incoming.mediaUrl,
        mediaMime: incoming.mediaMime,
        mediaName: incoming.mediaName,
      ).label(l);
    }

    expect(label(url, oob: false), url);
    expect(label(url, oob: true), 'notes');
    expect(label('drawing.png', oob: true), 'drawing.png');
  });

  test('XMPP and Matrix show the same image name and type', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const jid = 'alice@example.org';
    const url =
        'aesgcm://files.example.org/download/My%20cat.png?token=hidden#secret';
    await db.conversationsDao.upsertChat(jid);
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value(jid),
        sender: const Value(jid),
        incoming: const Value(true),
        timestamp: Value(DateTime.utc(2026)),
        body: const Value(url),
        mediaUrl: const Value(url),
      ),
    );
    final xmpp = (await db.messagesDao.watchLastMessage(jid).first)!;
    expect(xmpp.label(l), 'My cat.png');

    final client = mx.Client(
      'preview',
      database: mx.MatrixSdkDatabase('preview', DriftMatrixStore(db)),
    );
    addTearDown(client.dispose);
    final room = _Room(client);
    MessagePreview matrix(Map<String, dynamic> content) => matrixMessagePreview(
      mx.Event(
        content: content,
        type: mx.EventTypes.Message,
        eventId: const mx.EventId(r'$event'),
        senderId: const mx.UserId('@alice:test'),
        originServerTs: DateTime.utc(2026),
        room: room,
      ),
    );
    expect(
      matrix({'msgtype': 'm.text', 'body': 'first'}).senderName,
      isNotEmpty,
    );
    applyMatrixState(
      room,
      mx.User(
        const mx.UserId('@alice:test'),
        room: room,
        membership: 'join',
        displayName: 'Alice / 艾丽丝',
      ),
    );
    final image = matrix({
      'msgtype': 'm.image',
      'body': 'a caption',
      'filename': 'My cat.png',
      'file': {'url': 'mxc://example.org/opaque'},
    });
    expect(image.kind, xmpp.kind);
    expect(image.label(l), xmpp.label(l));
    expect(image.label(l, group: true), 'Alice / 艾丽丝: My cat.png');
    expect(
      matrix({'msgtype': 'm.text', 'body': 'hello'}).label(l, group: true),
      'Alice / 艾丽丝: hello',
    );
    expect(
      matrix({
        'msgtype': 'm.video',
        'body': 'mxc://example.org/opaque',
        'url': 'mxc://example.org/opaque',
      }).label(l),
      'Video',
    );
    expect(
      matrix({
        'msgtype': 'm.audio',
        'body': 'song.ogg',
        'url': 'mxc://example.org/opaque',
      }).label(l),
      'song.ogg',
    );
    expect(
      matrix({'msgtype': 'm.text', 'body': 'https://example.org'}).label(l),
      'https://example.org',
    );
  });

  test('file names take priority over URLs and local paths', () {
    expect(
      messagePreview(
        body: 'upload',
        own: true,
        mediaName: r'C:\docs\report.pdf',
        mediaUrl: 'https://example.org/id?token=hidden',
      ).label(l),
      'You: report.pdf',
    );
    expect(
      messagePreview(
        body: '',
        own: false,
        mediaUrl: 'https://example.org/clip.mp4?token=a#b',
      ).label(l),
      'clip.mp4',
    );
    expect(
      messagePreview(
        body: '',
        own: false,
        mediaName: 'photo',
        mediaMime: 'image/jpeg',
      ).label(l),
      'photo',
    );
    expect(
      messagePreview(
        body: '',
        own: false,
        mediaName: const StickerMessageMeta(description: 'cat').encode(),
      ).label(l),
      'cat',
    );
  });

  test('preserve ordinary links and hide retracted or unreadable content', () {
    const url = 'https://example.org/news?item=4';
    expect(messagePreview(body: url, own: false, mediaUrl: url).label(l), url);
    expect(
      messagePreview(
        body: url,
        own: false,
        mediaName: 'private.pdf',
        retracted: true,
      ).label(l),
      l.previewRetracted,
    );
    expect(
      messagePreview(
        body: url,
        own: false,
        mediaName: 'private.pdf',
        decryptionFailed: true,
      ).label(l),
      l.unableToDecrypt,
    );
  });
}
