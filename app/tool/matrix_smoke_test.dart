// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/login_failure.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/store.dart';
import 'package:resonchat/ui/login/login_viewmodel.dart';

class _Server extends mx.FakeMatrixApi {
  Map<String, dynamic>? encrypted;
  final readMarkers = <Map<String, dynamic>>[];
  int typingRequests = 0;
  Uri? discovery;
  bool rejectPassword = false;
  final syncTimeouts = <String?>[];
  Completer<void>? interruptSync;
  @override
  Future<http.Response> mockIntercept(http.Request request) async {
    if (request.url.path.endsWith('/read_markers')) {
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
      return http.Response(r'{"event_id":"$echo"}', 200);
    }
    return super.mockIntercept(request);
  }
}

/// Run after flutter build linux --debug. All requests stay inside FakeMatrixApi.
void main() {
  test(
    'password login, sync, encrypted device and session restoration',
    () async {
      await vod.init(libraryPath: 'build/linux/x64/debug/bundle/lib/');
      final db = AppDatabase(NativeDatabase.memory());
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
          database: mx.MatrixSdkDatabase(current.id, store),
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
        device = session.client.deviceID;
        expect(device, isNotNull);
        expect(
          await session.conversations.watch(archived: false).first,
          isNotEmpty,
        );
        final room = session.client.rooms.firstWhere(
          (r) => r.encrypted && r.membership == mx.Membership.join,
        );
        final server = session.network as _Server;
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
        final timestamp = latest.lastEvent!.originServerTs;
        await messaging.markRead(timestamp);
        await messaging.markRead(timestamp);
        final marker = server.readMarkers.single;
        expect(marker['m.read.private'], latest.lastEvent!.eventId);
        expect(marker.containsKey('m.read'), isFalse);

        const text = 'ResonChat encrypted test';
        final result = await session
            .messaging(room.id)
            .sendText(
              text,
              l10n: lookupAppLocalizations(const Locale('en')),
              onQueued: () {},
            );
        expect(result.sent, isTrue);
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
        final decrypted = await session.client.encryption!.decryptRoomEvent(
          echo,
        );
        expect(decrypted.body, text);
        final security = matrixMessageSecurity(decrypted);
        expect(security.scheme, EncryptionScheme.megolm);
        expect(security.decryptionFailed, isFalse);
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
    },
  );
}
