// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:http/http.dart' as http;
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart' as mx;
import 'package:vodozemac/vodozemac.dart' as crypto;

import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/persistence/global/auto_reply.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/delivery.dart';
import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/login_failure.dart';
import 'package:resonchat/protocols/matrix/messaging.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_devices_viewmodel.dart';
import 'package:resonchat/ui_features/login/login_viewmodel.dart';

class _Server extends mx.FakeMatrixApi {
  Map<String, dynamic>? encrypted;
  Completer<void>? autoReplySent;
  final readMarkers = <Map<String, dynamic>>[];
  bool rejectMarker = false;
  int typingRequests = 0;
  String deviceName = 'Desktop';
  String? updatedDevice;
  Map<String, dynamic> ignored = {
    'ignored_users': {
      '@old:example.org': {'note': 'preserve'},
    },
  };

  Uri? discovery;
  bool rejectPassword = false;
  final syncTimeouts = <String?>[];
  Completer<void>? interruptSync;
  @override
  Future<http.Response> mockIntercept(http.Request request) async {
    if (request.url.path.contains('/client/v3/devices/')) {
      final id = request.url.pathSegments.last;
      if (request.method == 'PUT') {
        updatedDevice = id;
        deviceName = jsonDecode(request.body)['display_name'] as String;
        return http.Response('{}', 200);
      }
      return http.Response(
        jsonEncode({'device_id': id, 'display_name': deviceName}),
        200,
      );
    }
    if (request.url.path.endsWith('/account_data/m.ignored_user_list')) {
      if (request.method == 'PUT') {
        ignored = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{}', 200);
      }
      return http.Response(jsonEncode(ignored), 200);
    }
    if (request.url.path.endsWith('/read_markers')) {
      if (rejectMarker) {
        return http.Response('{"errcode":"M_FORBIDDEN","error":"test"}', 403);
      }
      readMarkers.add(jsonDecode(request.body) as Map<String, dynamic>);
      return http.Response('{}', 200);
    }
    if (request.url.path.contains('/typing/')) {
      typingRequests++;
      return http.Response('{}', 200);
    }
    if (request.url.path.endsWith('/sync')) {
      syncTimeouts.add(request.url.queryParameters['timeout']);
      final interruption = interruptSync;
      if (interruption != null) {
        interruptSync = null;
        await interruption.future;
        throw http.ClientException('offline');
      }
    }
    if (request.url.path == '/.well-known/matrix/client') {
      discovery = request.url;
    }
    if (rejectPassword &&
        request.method == 'POST' &&
        request.url.path.endsWith('/login')) {
      return http.Response(
        '{"errcode":"M_FORBIDDEN","error":"private detail"}',
        403,
      );
    }
    if (request.url.path.contains('/send/m.room.encrypted/')) {
      encrypted = jsonDecode(request.body) as Map<String, dynamic>;
      if (autoReplySent case final signal?) {
        signal.complete();
        autoReplySent = null;
        return http.Response(r'{"event_id":"$automatic"}', 200);
      }
      return http.Response(r'{"event_id":"$echo"}', 200);
    }
    return super.mockIntercept(request);
  }
}

/// Run after flutter build linux --debug. All requests stay inside FakeMatrixApi.
void main() {
  test('password login, sync, encrypted device and session restoration', () async {
    await vod.init(libraryPath: 'build/linux/x64/debug/bundle/lib/');
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final config = MatrixConfig.login(
      '@test:fakeServer.notExisting',
      'fixture',
    );
    final account = StoredAccount(id: 'matrix', config: config);
    final store = DriftMatrixStore(db);
    MatrixSession create(StoredAccount current) {
      final network = _Server();
      final client = mx.Client(
        current.id,
        httpClient: network,
        database: MatrixDatabase(current.id, store),
      );
      mx.FakeMatrixApi.client = client;
      return MatrixSession(
        current,
        client,
        network,
        store,
        ConversationVisibility(),
      );
    }

    final rejected = create(
      StoredAccount(
        id: account.id,
        config: MatrixConfig.login(
          '@test:fakeServer.notExisting:1337',
          'wrong',
        ),
      ),
    );
    try {
      final server = rejected.network as _Server;
      server.rejectPassword = true;
      await expectLater(
        rejected.connect(),
        throwsA(
          isA<MatrixLoginException>().having(
            (e) =>
                LoginResult.matrix(e)
                    .message(lookupAppLocalizations(const Locale('zh'))),
            'localized rejection',
            '服务器拒绝登录。请检查 Matrix 用户 ID 和密码。 (M_FORBIDDEN)',
          ),
        ),
      );
      expect(server.discovery?.port, 1337);
    } finally {
      await rejected.dispose();
    }
    final session = create(account);
    String? device;
    try {
      final login = session.connect();
      expect(session.connect(), same(login));
      expect(await login.timeout(const Duration(seconds: 20)), isTrue);
      expect(session.client.encryptionEnabled, isTrue);
      final requests = [
        for (final name in ['alice', 'bob'])
          KeyVerification(
            encryption: session.client.encryption!,
            userId: mx.UserId('@$name:example.com'),
          ),
      ];
      for (final request in requests) {
        session.trackVerification(request);
      }
      requests.first.setState(KeyVerificationState.done);
      expect(session.pendingVerifications.single, same(requests.last));
      requests.last.setState(KeyVerificationState.error);
      expect(session.pendingVerifications, isEmpty);
      device = session.client.deviceID;
      expect(device, isNotNull);
      expect(
        await session.conversations.watch(archived: false).first,
        isNotEmpty,
      );
      final room = session.client.rooms.firstWhere(
        (r) => r.encrypted && r.membership == mx.Membership.join,
      );
      final group = crypto.GroupSession();
      final exported = [
        {
          'algorithm': 'm.megolm.v1.aes-sha2',
          'room_id': room.id,
          'session_id': group.sessionId,
          'session_key': group.toInbound().exportAtFirstKnownIndex(),
          'sender_key': crypto.Account().identityKeys.curve25519.toBase64(),
          'forwarding_curve25519_key_chain': <String>[],
        },
      ];
      final encrypted = group.encrypt('imported history');
      expect(
        await importMegolm(
          session.client,
          () => Stream.fromIterable(exported.cast<Map<String, dynamic>>()),
        ),
        1,
      );
      expect(
        await importMegolm(
          session.client,
          () => Stream.fromIterable(exported.cast<Map<String, dynamic>>()),
        ),
        0,
      );
      final key = await session.client.encryption!.keyManager
          .loadInboundGroupSession(room.id, group.sessionId);
      expect(
        key!.inboundGroupSession!.decrypt(encrypted).plaintext,
        'imported history',
      );
      final server = session.network as _Server;
      final container = ProviderContainer();
      try {
        final settings = matrixAccountDevicesProvider(session);
        container.listen(settings, (_, _) {});
        expect(await container.read(settings.future), 'Desktop');
        await container.read(settings.notifier).rename('Laptop');
        expect(server.updatedDevice, device);
        expect(server.deviceName, 'Laptop');
        expect(container.read(settings).requireValue, 'Laptop');
      } finally {
        container.dispose();
      }
      final joined = session.client.rooms.length;
      const blocked = '@stranger:example.org';
      await session.blocks.set(blocked, true);
      expect(session.blocks.contains(blocked), isTrue);
      expect(server.ignored['ignored_users'], contains(blocked));
      await session.blocks.set(blocked, false);
      expect(server.ignored['ignored_users'], {
        '@old:example.org': {'note': 'preserve'},
      });
      expect(session.client.rooms.length, joined);
      final latest = session.client.rooms.firstWhere(
        (r) =>
            r.membership == mx.Membership.join &&
            r.lastEvent?.status.isSynced == true,
      );
      final messaging = session.messaging(latest.id);
      session.sendTypingNotifications = false;
      session.client.receiptsPublicByDefault = false;
      await messaging.type(TypingState.composing);
      expect(server.typingRequests, 0);
      final event = latest.lastEvent!;
      final visible = matrixMessage(event, event, '');
      server.rejectMarker = true;
      await expectLater(messaging.markRead(visible), throwsA(anything));
      server.rejectMarker = false;
      await messaging.markRead(visible);
      await messaging.markRead(visible);
      final marker = server.readMarkers.single;
      expect(marker['m.read.private'], latest.lastEvent!.eventId);
      expect(marker.containsKey('m.read'), isFalse);

      // FakeMatrixApi supplies device keys for Alice, not the default DM peer.
      const peer = '@alice:example.com';
      session.client.accountData['m.direct'] = mx.BasicEvent(
        type: 'm.direct',
        content: {
          peer: [room.id],
        },
      );
      room.summary
        ..mJoinedMemberCount = 2
        ..mInvitedMemberCount = 0;
      const text = 'ResonChat encrypted test';
      final result = await MatrixMessaging(session, room.id).sendText(
        text,
        l10n: lookupAppLocalizations(const Locale('en')),
        onQueued: () {},
        threadId: r'$root',
      );
      expect(result.sent, isTrue, reason: result.failureReason);
      final content = (session.network as _Server).encrypted!;
      expect(content['algorithm'], 'm.megolm.v1.aes-sha2');
      expect(jsonEncode(content), isNot(contains(text)));
      final echo = mx.Event(
        content: content,
        type: mx.EventTypes.Encrypted,
        eventId: const mx.EventId(r'$echo'),
        senderId: session.client.userID!,
        originServerTs: DateTime.now(),
        room: room,
      );
      expect(matrixMessageSecurity(echo).decryptionFailed, isTrue);
      final decrypted = await session.client.encryption!.decryptRoomEvent(echo);
      expect(decrypted.body, text);
      final message = matrixMessage(decrypted, decrypted, '');
      expect(message.threadId, r'$root');
      expect(message.replyTo, isEmpty);
      expect(decrypted.inReplyToEventId(), r'$root');
      final root = mx.Event(
        content: {'msgtype': 'm.text', 'body': 'Root'},
        type: mx.EventTypes.Message,
        eventId: const mx.EventId(r'$root'),
        senderId: session.client.userID!,
        originServerTs: DateTime.now(),
        room: room,
      );
      expect(
        matrixMessage(root, root, '', roots: {message.threadId}).threadId,
        root.eventId,
      );
      final reply = mx.Event(
        content: {
          'msgtype': 'm.text',
          'body':
              '> <@sender:example.org> old text\n> second line\n\nQuoted reply',
          'm.relates_to': {
            'rel_type': 'm.thread',
            'event_id': root.eventId,
            'm.in_reply_to': {'event_id': decrypted.eventId},
            'is_falling_back': false,
          },
        },
        type: mx.EventTypes.Message,
        eventId: const mx.EventId(r'$reply'),
        senderId: session.client.userID!,
        originServerTs: DateTime.now(),
        room: room,
      );
      final quoted = matrixMessage(reply, reply, '');
      expect(quoted.replyTo, decrypted.eventId);
      expect(quoted.body, 'Quoted reply');
      final security = matrixMessageSecurity(decrypted);
      expect(security.scheme, EncryptionScheme.megolm);
      expect(security.decryptionFailed, isFalse);
      server.encrypted = null;
      await db.translationsDao.setChatAutoTranslate(
        chatJid: room.id,
        lang: 'en',
      );
      final english = lookupAppLocalizations(const Locale('en'));
      final failed = await MatrixMessaging(session, room.id).sendText(
        'do not send',
        l10n: english,
        onQueued: () =>
            fail('Translation failure must not queue original text'),
      );
      expect(failed.failureReason, english.translationNotConfigured);
      expect(server.encrypted, isNull);
      // Forwarding and auto-replies bypass the composer translation setting.
      expect(
        await session.messaging(room.id).forward([
          message,
        ], lookupAppLocalizations(const Locale('en'))),
        1,
      );
      expect(server.encrypted, isNotNull);
      expect(server.encrypted, isNot(contains('m.relates_to')));
      expect(jsonEncode(server.encrypted), isNot(contains(text)));

      // A live DM triggers an encrypted notice, independently of push rules.
      await saveAutoReply(
        const AutoReplyConfig(
          enabled: true,
          rules: [AutoReplyRule(id: '1', pattern: 'ping', reply: 'away')],
        ),
      );
      final signal = server.autoReplySent = Completer<void>();
      void incoming(String type, String body) {
        session.client.onTimelineEvent.add(
          mx.Event(
            content: {'msgtype': type, 'body': body},
            type: mx.EventTypes.Message,
            eventId: mx.EventId('\$$type'),
            senderId: const mx.UserId(peer),
            originServerTs: DateTime.now(),
            room: room,
          ),
        );
      }

      incoming('m.notice', 'ignore');
      incoming('m.text', 'ping');
      await signal.future.timeout(const Duration(seconds: 5));
      final automatic = await session.client.encryption!.decryptRoomEvent(
        mx.Event(
          content: server.encrypted!,
          type: mx.EventTypes.Encrypted,
          eventId: const mx.EventId(r'$automatic'),
          senderId: session.client.userID!,
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      expect(automatic.messageType, mx.MessageTypes.Notice);
      expect(automatic.text, 'away');

      // Unlike live replies, scheduled text remains a regular Matrix message.
      await db.translationsDao.setChatAutoTranslate(
        chatJid: room.id,
        lang: null,
      );
      var now = DateTime.utc(2026, 1, 2);
      final box = Outbox(MatrixDelivery(session), db, now: () => now);
      try {
        server.encrypted = null;
        final due = now.add(const Duration(hours: 1));
        await box.scheduleText(room.id, 'scheduled', due, english);
        now = due.add(const Duration(minutes: 10));
        await box.schedule.refresh();
        final task = (await box.schedule.watch().first).single;
        expect(task.needsConfirmation, isTrue);
        expect(server.encrypted, isNull);
        room.summary.mJoinedMemberCount = 3;
        expect(await box.schedule.confirm(task), isFalse);
        expect(server.encrypted, isNull);
        room.summary.mJoinedMemberCount = 2;
        expect(await box.schedule.confirm(task), isTrue);
        final scheduled = await session.client.encryption!.decryptRoomEvent(
          mx.Event(
            content: server.encrypted!,
            type: mx.EventTypes.Encrypted,
            eventId: const mx.EventId(r'$scheduled'),
            senderId: session.client.userID!,
            originServerTs: DateTime.now(),
            room: room,
          ),
        );
        expect(scheduled.messageType, mx.MessageTypes.Text);
        expect(scheduled.text, 'scheduled');
      } finally {
        box.close();
      }
    } finally {
      await session.dispose();
    }
    final restored = create(StoredAccount.fromJson(account.toJson()));
    try {
      final server = restored.network as _Server;
      final offline = server.interruptSync = Completer<void>();
      restored.client.syncErrorTimeoutSec = 0;
      expect(await restored.connect(), isTrue);
      expect(restored.status, ConnectionStatus.connecting);
      expect(restored.client.rooms, isNotEmpty);
      final online = restored.changes.firstWhere(
        (_) => restored.status == ConnectionStatus.connected,
      );
      offline.complete();
      await online.timeout(const Duration(seconds: 5));
      expect(server.syncTimeouts.take(2), ['0', '0']);
      expect(restored.client.deviceID, device);
      expect(restored.client.encryptionEnabled, isTrue);
    } finally {
      await restored.dispose();
    }
  });
}
