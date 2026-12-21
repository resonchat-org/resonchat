// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:ui';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class _Service extends Fake implements XmppService {
  @override
  Set<String> blockedJids = {};
  int i = 0;
  @override
  String allocateStanzaId() => 'id${++i}';
}

class _Session extends Fake implements XmppSession {
  @override
  final _Service xmpp = _Service();
  @override
  bool outboxReady = false;
  final sent = <(String, String?, Track?)>[];
  @override
  MessagingService messaging(String id, {SendOptions? options}) =>
      _Sender(this, options as XmppSendOptions);
  @override
  ConnectionStatus status = ConnectionStatus.disconnected;
}

class _Sender extends Fake implements MessagingService {
  _Sender(this.session, this.options);
  final _Session session;
  final XmppSendOptions options;
  @override
  Future<ChatSendResult> sendText(
    String text, {
    required AppLocalizations l10n,
    required void Function() onQueued,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  }) async {
    session.sent.add((text, options.originId, options.pinnedTrack));
    return const ChatSendResult(sent: true, queued: true);
  }
}

void main() {
  const id = 'alice@example.org';
  late AppDatabase db;
  late PrefsDatabase prefs;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    prefs = PrefsDatabase(NativeDatabase.memory());
    installAppPrefs(prefs);
    await db.upsertChat(id);
  });
  tearDown(() async {
    await db.close();
    await prefs.close();
  });

  test('a damaged queue is preserved and does not block other chats', () async {
    final session = _Session();
    final outbox = Outbox(session, db);
    final broken = Outbox.key('aaa');
    await db.setMetaValue(broken, '[{}]');
    final l = lookupAppLocalizations(const Locale('en'));
    await db.setTrackOverride(id, Track.standard);
    await outbox.enqueue(id, 'ok', l);
    session.status = ConnectionStatus.connected;
    session.outboxReady = true;
    await outbox.drain();
    expect(session.sent, [('ok', 'id1', Track.standard)]);
    expect(await db.metaValue(broken), '[{}]');
    outbox.close();
  });

  test(
    'removing a message cannot delete an attachment owned by another chat',
    () async {
      final outbox = Outbox(_Session(), db);
      addTearDown(outbox.close);
      await outbox.enqueue(
        id,
        'file',
        lookupAppLocalizations(const Locale('en')),
        bytes: [42],
      );
      await db.customStatement(
        "UPDATE queued_files SET conversation = 'other'",
      );
      expect(await db.queuedFile(id, 'id1'), isNull);
      await outbox.remove(id, 'id1');
      expect(await db.queuedFile('other', 'id1'), [42]);
    },
  );

  for (final blocked in [false, true]) {
    test(
      blocked
          ? 'blocked contacts stay queued'
          : 'connected sessions wait for bootstrap',
      () async {
        final session = _Session();
        final outbox = Outbox(session, db);
        addTearDown(outbox.close);
        await db.setTrackOverride(id, Track.standard);
        await outbox.enqueue(
          id,
          'pending',
          lookupAppLocalizations(const Locale('en')),
        );
        session.status = ConnectionStatus.connected;
        session.outboxReady = blocked;
        if (blocked) session.xmpp.blockedJids.add(id);
        outbox.update();
        expect(outbox.online, blocked);
        await outbox.drain();
        expect(session.sent, isEmpty);
        session.xmpp.blockedJids.clear();
        session.outboxReady = true;
        outbox.update();
        await outbox.drain();
        expect(session.sent, [('pending', 'id1', Track.standard)]);
      },
    );
  }

  test(
    'concurrent drains respect per-message tracks, consent and FIFO order',
    () async {
      final session = _Session();
      final outbox = Outbox(session, db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      for (final (text, track) in [
        ('first', Track.standard),
        ('second', Track.none),
        ('third', Track.pq),
      ]) {
        await db.setTrackOverride(id, track);
        await outbox.enqueue(id, text, l);
      }
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await outbox.drain();
      expect(session.sent, [('first', 'id1', Track.standard)]);
      await db.acknowledgePlaintext(id);
      await Future.wait([outbox.drain(), outbox.drain()]);
      expect(session.sent, [
        ('first', 'id1', Track.standard),
        ('second', 'id2', Track.none),
        ('third', 'id3', Track.pq),
      ]);
    },
  );

  test(
    'outbox survives database reopen, skips existing echo and cleans file',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/account.db');
      final l = lookupAppLocalizations(const Locale('en'));
      final session = _Session();
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      await db.upsertChat(id);
      final outbox = Outbox(session, db);
      await outbox.enqueue(id, 'one', l, thread: 'thread');
      await outbox.enqueue(id, 'photo.png', l, bytes: [1, 2, 3]);
      outbox.close();
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      final restored = Outbox(session, db);
      final entries = Outbox.decode(await db.metaValue(Outbox.key(id)));
      expect(entries.first['thread'], 'thread');
      expect(await db.queuedFile(id, 'id2'), [1, 2, 3]);
      for (final item in entries) {
        await db.insertMessageRow(
          MessagesCompanion.insert(
            chatJid: id,
            sender: 'me',
            body: 'sent',
            incoming: false,
            stanzaId: Value(item['id'] as String),
          ),
        );
      }
      session.status = ConnectionStatus.connected;
      await restored.remove('wrong', 'id2');
      expect(await db.queuedFile(id, 'id2'), [1, 2, 3]);
      session.outboxReady = true;
      await restored.drain();
      expect(await db.metaValue(Outbox.key(id)), isNull);
      expect(await db.queuedFile(id, 'id2'), isNull);
      restored.close();
    },
  );
}
