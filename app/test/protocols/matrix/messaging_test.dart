// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' show Locale;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/protocols/matrix/messaging.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

class _Client extends Fake implements mx.Client {
  _Client(DriftMatrixStore store)
    : database = MatrixDatabase('messages', store);

  @override
  final MatrixDatabase database;
}

class _Room extends Fake implements mx.Room {
  final bodies = <String>[];

  @override
  bool get encrypted => false;

  @override
  Future<String?> sendTextEvent(
    String message, {
    String? txid,
    mx.Event? inReplyTo,
    mx.EventId? editEventId,
    bool parseMarkdown = true,
    bool parseCommands = true,
    String msgtype = mx.MessageTypes.Text,
    mx.EventId? threadRootEventId,
    mx.EventId? threadLastEventId,
    StringBuffer? commandStdout,
    bool addMentions = true,
    bool displayPendingEvent = true,
  }) async {
    bodies.add(message);
    return r'$event';
  }
}

class _Session extends Fake implements MatrixSession {
  _Session(AccountDatabase db) : store = DriftMatrixStore(db);

  @override
  final DriftMatrixStore store;
  @override
  late final _Client client = _Client(store);
  @override
  late final rooms = MatrixRooms(this);
  final target = _Room();

  @override
  mx.Room room(String id) => target;

  @override
  bool get closed => false;
}

void main() {
  test(
    'legacy translation setting does not change Matrix text sends',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const roomId = '!room:test';
      await db
          .into(db.chatTranslateSettings)
          .insert(
            ChatTranslateSettingsCompanion.insert(chatJid: roomId, lang: 'en'),
          );
      final session = _Session(db);
      final result = await MatrixMessaging(session, roomId, transactionId: 'tx')
          .sendText(
            '原始消息',
            l10n: lookupAppLocalizations(const Locale('en')),
            onQueued: () {},
          );

      expect(result.sent, isTrue, reason: result.failureReason);
      expect(session.target.bodies, ['原始消息']);
      expect(
        await db.translationsDao.watchMessageTranslations(roomId).first,
        isEmpty,
      );
    },
  );
}
