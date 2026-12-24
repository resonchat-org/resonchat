// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/sticker_library.dart';
import 'package:resonchat/protocols/matrix/messaging.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/store.dart';

class _Client extends Fake implements mx.Client {
  int uploads = 0;
  @override
  Future<Uri> uploadContent(
    Uint8List file, {
    String? filename,
    String? contentType,
  }) async => Uri.parse('mxc://example.org/${++uploads}');
}

class _Room extends Fake implements mx.Room {
  @override
  bool get encrypted => false;
  final events = <(String, Map<String, dynamic>)>[];
  @override
  Future<mx.EventId?> sendEvent(
    Map<String, dynamic> content, {
    String type = mx.EventTypes.Message,
    String? txid,
    mx.Event? inReplyTo,
    mx.EventId? editEventId,
    mx.EventId? threadRootEventId,
    mx.EventId? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    events.add((type, content));
    return const mx.EventId(r'$event');
  }
}

class _Session extends Fake implements MatrixSession {
  _Session(AppDatabase db) : store = DriftMatrixStore(db);
  @override
  final DriftMatrixStore store;
  @override
  final _Client client = _Client();
  @override
  late final rooms = MatrixRooms(this);
  final target = _Room();
  @override
  mx.Room room(String id) => target;
}

void main() {
  test(
    'custom albums share one Matrix upload across m.sticker and m.image',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final session = _Session(db);
      final bytes = img.encodePng(img.Image(width: 8, height: 4));
      final library = StickerLibrary(db);
      final cats = (await library.saveAlbum('Cats'))!;
      final pets = (await library.saveAlbum('Pets'))!;
      final saved = await library.save(bytes, 'image/png', {cats, pets});
      expect(await db.albumStickers(), isEmpty);
      final l = lookupAppLocalizations(const Locale('en'));
      for (final image in [false, true]) {
        final sender = MatrixMessaging(
          session,
          '!room:test',
          transactionId: 'tx-$image',
        );
        final albumId = image ? pets : cats;
        final item = (await library.watchAlbum(albumId).first).single;
        expect(item.albumId, albumId);
        expect(item.resourceId, saved.resourceId);
        final result = await sender.sendSticker(
          item.outgoing(asImage: image),
          l10n: l,
        );
        expect(result.sent, isTrue);
      }
      expect(session.client.uploads, 1);
      final events = session.target.events;
      expect(events.first.$1, 'm.sticker');
      expect(events.first.$2.containsKey('msgtype'), isFalse);
      expect(events.last.$1, 'm.room.message');
      expect(events.last.$2['msgtype'], 'm.image');
      expect(events.last.$2['url'], events.first.$2['url']);
    },
  );
}
