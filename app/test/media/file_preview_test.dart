// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/timeline.dart';

class _Room extends Fake implements mx.Room {
  @override
  mx.Membership membership = mx.Membership.join;
  @override
  mx.JoinRules? joinRules;
  @override
  bool get isSpace => false;
  @override
  mx.UserId? directChatMatrixID;
}

class _Blocks extends Fake implements MatrixBlocks {
  @override
  bool contains(String? id) => id == '@blocked:test';
}

class _Matrix extends Fake implements MatrixSession {
  final current = _Room();
  @override
  final account = const StoredAccount(
    id: 'matrix',
    config: MatrixConfig('@me:test'),
  );
  @override
  mx.Room room(String id) => current;
  @override
  final blocks = _Blocks();
}

ChatMessage message(String id, String sender, {bool incoming = true}) =>
    ChatMessage(
      id: '1',
      conversationId: id,
      sender: sender,
      body: '',
      timestamp: DateTime.utc(2026),
      security: const MessageSecurity.plaintext(),
      incoming: incoming,
      sendStatus: 0,
    );

void main() {
  test(
    'XMPP strangers, pending requests and blocked contacts stay manual',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const peer = 'alice@test';
      final timeline = XmppTimeline(db, XmppService(), peer);
      final event = message(peer, 'alice@test/Phone');
      await db.conversationsDao.upsertChat(peer);
      expect(await timeline.allowsAutomaticPreviews(event), isFalse);
      await db.conversationsDao.reviewPeer(peer);
      expect(await timeline.allowsAutomaticPreviews(event), isFalse);
      await db.conversationsDao.resolveMessageRequest(peer, accept: true);
      expect(await timeline.allowsAutomaticPreviews(event), isTrue);
      expect(
        await timeline.allowsAutomaticPreviews(message(peer, 'stranger@test')),
        isFalse,
      );
      timeline.xmpp.blockedJids = {peer};
      expect(await timeline.allowsAutomaticPreviews(event), isFalse);
    },
  );

  test('XMPP public or unknown rooms cannot inherit DM trust or own-message exceptions', () async {
    const room = 'room@muc.test';
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.conversationsDao.upsertChat(room, isGroup: true);
    await db.metadataDao.setMetaValue('trusted:$room', '1');
    final timeline = XmppTimeline(db, XmppService(), room);
    expect(
      await timeline.allowsAutomaticPreviews(
        message(room, 'me', incoming: false),
      ),
      isFalse,
    );
    const features = ['muc_membersonly', 'muc_nonanonymous'];
    expect(isUnlistedPrivateGroup(features), isTrue);
    expect(isUnlistedPrivateGroup([...features, 'muc_public']), isFalse);
    expect(isUnlistedPrivateGroup(['muc_open']), isFalse);
    expect(isUnlistedPrivateGroup([]), isFalse);
  });

  test(
    'Matrix requires joined, invite-only rooms and correct DM sender',
    () async {
      final session = _Matrix();
      const id = '!room:test';
      final timeline = MatrixTimeline(session, id);
      final event = message(id, '@alice:test');
      for (final rule in [null, mx.JoinRules.public, mx.JoinRules.knock]) {
        session.current.joinRules = rule;
        expect(await timeline.allowsAutomaticPreviews(event), isFalse);
      }
      session.current.joinRules = mx.JoinRules.invite;
      expect(await timeline.allowsAutomaticPreviews(event), isTrue);
      session.current.directChatMatrixID = const mx.UserId('@alice:test');
      expect(await timeline.allowsAutomaticPreviews(event), isTrue);
      expect(
        await timeline.allowsAutomaticPreviews(message(id, '@other:test')),
        isFalse,
      );
      session.current.membership = mx.Membership.invite;
      expect(await timeline.allowsAutomaticPreviews(event), isFalse);
      session.current.membership = mx.Membership.join;
      session.current.joinRules = mx.JoinRules.public;
      expect(await timeline.allowsAutomaticPreviews(event), isFalse);
    },
  );

  test(
    'streaming cap stops oversized downloads without draining excess data',
    () async {
      var sent = 0;
      Stream<List<int>> chunks() async* {
        for (var i = 0; i < 5; i++) {
          sent++;
          yield [1, 2];
        }
      }

      await expectLater(
        readMediaResponse(http.StreamedResponse(chunks(), 200), maxBytes: 3),
        throwsA(isA<DownloadTooLarge>()),
      );
      expect(sent, 2);
      // The response body never arrives. A known oversized response must
      // cancel its subscription immediately without waiting for a chunk.
      var cancelled = false;
      final body = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
        },
      );
      addTearDown(body.close);
      await expectLater(
        readMediaResponse(
          http.StreamedResponse(body.stream, 200, contentLength: 10),
          maxBytes: 3,
        ),
        throwsA(isA<DownloadTooLarge>()),
      );
      expect(cancelled, isTrue);
      expect(
        await readMediaResponse(
          http.StreamedResponse(Stream.value([1, 2]), 200),
          maxBytes: 2,
        ),
        [1, 2],
      );
    },
  );
}
