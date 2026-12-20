// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/media_store_io.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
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
  final xmpp = _Service();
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

  test('review isolates the request until explicit acceptance', () async {
    expect(await prefs.strangerMessages(), StrangerMessages.review);
    expect(await prefs.strangerCalls(), isFalse);
    expect(await prefs.strangerAlerts(), isFalse);
    await db.reviewPeer(id);
    await db.insertMessageRow(
      MessagesCompanion.insert(
        chatJid: id,
        sender: id,
        body: 'secret',
        incoming: true,
      ),
    );
    expect(await db.searchMessages('secret').first, isEmpty);
    expect(await db.watchChats().first, isEmpty);
    expect((await db.watchChats(requestsOnly: true).first).single.jid, id);
    final restored = db.watchChats().firstWhere((rows) => rows.isNotEmpty);
    await db.resolveMessageRequest(id, accept: true);
    expect((await restored).single.jid, id);
    expect(await db.searchMessages('secret').first, hasLength(1));
    expect(await db.knownPeer(id), isTrue);
    expect(await db.watchChats(requestsOnly: true).first, isEmpty);
  });

  test(
    'reconnect waits for bootstrap, preserves track and sends in order once',
    () async {
      final session = _Session();
      final outbox = Outbox(session, db);
      final l = lookupAppLocalizations(const Locale('en'));
      await db.setTrackOverride(id, Track.standard);
      await outbox.enqueue(id, 'first', l);
      await db.setTrackOverride(id, Track.none);
      await outbox.enqueue(id, 'second', l);
      session.status = ConnectionStatus.connected;
      outbox.update();
      expect(session.sent, isEmpty);
      session.outboxReady = true;
      session.xmpp.blockedJids.add(id);
      await outbox.drain();
      expect(session.sent, isEmpty);
      session.xmpp.blockedJids.clear();
      outbox.update();
      await outbox.drain();
      expect(session.sent, [('first', 'id1', Track.standard)]);
      await db.acknowledgePlaintext(id);
      await Future.wait([outbox.drain(), outbox.drain()]);
      expect(session.sent, [
        ('first', 'id1', Track.standard),
        ('second', 'id2', Track.none),
      ]);
      outbox.close();
    },
  );

  test(
    'private recipient survives a failed send until the row is discarded',
    () async {
      await XmppMessageStore(db).insertMessage(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'private',
          incoming: false,
          stanzaId: const Value('private'),
          sendStatus: const Value(MessageSendStatus.sendFailed),
        ),
        privateRecipient: 'alice',
      );
      final row = (await db.messageWithStanzaId(id, 'private'))!;
      expect(await db.metaValue('pm:private'), 'alice');
      expect(await db.discardFailed(row.id, 'elsewhere'), 0);
      expect(await db.discardFailed(row.id, id), 1);
      expect(await db.metaValue('pm:private'), isNull);
    },
  );

  test('reject removes only a pending chat', () async {
    await db.resolveMessageRequest(id, accept: false);
    expect(await db.getChat(id), isNotNull);
    await db.reviewPeer(id);
    await db.resolveMessageRequest(id, accept: false);
    expect(await db.getChat(id), isNull);
  });

  test(
    'history retains previous versions and receipts until deletion',
    () async {
      await db.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'original',
          incoming: false,
          stanzaId: const Value('id'),
          sendStatus: const Value(MessageSendStatus.waiting),
        ),
      );
      final row = (await db.messageWithStanzaId(id, 'id'))!;
      await db.updateSendStatus(id, 'id', MessageSendStatus.send);
      await db.updateSendStatus(id, 'id', MessageSendStatus.sendReceived);
      for (final body in ['second', 'third']) {
        await db.updateMessageRow(
          row.id,
          MessagesCompanion(body: Value(body), editedAt: Value(DateTime.now())),
        );
      }
      final values = await db.messageHistory(row.id);
      expect(values.map((v) => v.value), [
        '${MessageSendStatus.send}',
        '${MessageSendStatus.sendReceived}',
        'original',
        'second',
      ]);
      await db.clearChatMessages(id);
      expect(await db.messageHistory(row.id), isEmpty);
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
      expect(await db.queuedFile('id2'), [1, 2, 3]);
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
      await restored.drain();
      expect(await db.metaValue(Outbox.key(id)), isNull);
      expect(await db.queuedFile('id2'), isNull);
      restored.close();
    },
  );

  test(
    'media is encrypted at rest and rejects corruption and unrelated files',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      MediaStore store() => MediaStore(supportDirectory: () async => dir);
      final original = Uint8List.fromList('private photo'.codeUnits);
      final path = await store().writeBytes(original, 'photo.jpg');
      final file = File(path);
      final encrypted = await file.readAsBytes();
      expect(String.fromCharCodes(encrypted), isNot(contains('private photo')));
      expect(await store().readBytes(path), original);
      encrypted[0] ^= 1;
      await file.writeAsBytes(encrypted);
      expect(await store().readBytes(path), isNull);
      final external = await File('${dir.path}/external').writeAsString('text');
      expect(await store().readBytes(external.path), isNull);
    },
  );
}
