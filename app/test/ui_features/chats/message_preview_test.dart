// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;
import 'package:moxxmpp/moxxmpp.dart' as xmpp;

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/matrix/store.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_mapper.dart';
import 'package:resonchat/ui_features/chats/message_preview.dart';

void main() {
  final l = lookupAppLocalizations(const Locale('en'));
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
    expect(label(url, oob: true), 'notes (File)');
    expect(label('drawing.png', oob: true), 'drawing.png (Image)');
  });

  test('XMPP and Matrix show the same image name and type', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const jid = 'alice@example.org';
    const url =
        'aesgcm://files.example.org/download/My%20cat.png?token=hidden#secret';
    await db.upsertChat(jid);
    await db.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value(jid),
        sender: const Value(jid),
        incoming: const Value(true),
        timestamp: Value(DateTime.utc(2026)),
        body: const Value(url),
        mediaUrl: const Value(url),
      ),
    );
    final xmpp = (await db.watchLastMessage(jid).first)!;
    expect(xmpp.label(l), 'My cat.png (Image)');

    final client = mx.Client(
      'preview',
      database: mx.MatrixSdkDatabase('preview', DriftMatrixStore(db)),
    );
    addTearDown(client.dispose);
    final room = mx.Room(id: const mx.RoomId('!room:test'), client: client);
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
      matrix({
        'msgtype': 'm.image',
        'body': 'a caption',
        'filename': 'My cat.png',
        'file': {'url': 'mxc://example.org/opaque'},
      }),
      xmpp,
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
      'song.ogg (Audio)',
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
      'You: report.pdf (File)',
    );
    expect(
      messagePreview(
        body: '',
        own: false,
        mediaUrl: 'https://example.org/clip.mp4?token=a#b',
      ).label(l),
      'clip.mp4 (Video)',
    );
    expect(
      messagePreview(
        body: '',
        own: false,
        mediaName: 'photo',
        mediaMime: 'image/jpeg',
      ).label(l),
      'photo (Image)',
    );
    expect(
      messagePreview(
        body: '',
        own: false,
        mediaName: const StickerMessageMeta(description: 'cat').encode(),
      ).label(l),
      'cat (Sticker)',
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
