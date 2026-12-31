// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/matrix/delivery.dart';
import 'package:resonchat/protocols/matrix/messaging.dart';
import 'package:resonchat/protocols/matrix/session.dart';

class _Room extends Fake implements mx.Room {
  @override
  bool encrypted = true;
  @override
  bool get isSpace => false;
  @override
  mx.Membership get membership => mx.Membership.join;
}

class _Session extends Fake implements MatrixSession {
  _Room? current;
  @override
  mx.Room? room(String id) => current;
}

class _Message extends Fake implements ChatMessage {
  @override
  String get conversationId => '!other:test';
}

void main() {
  test('closing before delivery never enters the Matrix transport', () async {
    final session = _Session()..current = _Room();
    final delivery = MatrixDelivery(session);
    final prepared = await delivery.prepare(
      outgoingJob('!a:test', 'token', 'text'),
    );
    expect(
      await delivery.deliver(
        prepared!,
        kind: DeliveryKind.message,
        isClosed: () => true,
        send: (_) async => fail('cancelled delivery'),
      ),
      isNull,
    );
  });

  test(
    'an unknown or encrypted room never replays a job as plaintext',
    () async {
      final session = _Session();
      final delivery = MatrixDelivery(session);
      final job = outgoingJob('!a:test', 'token', 'text');
      final unavailable = await delivery.prepare(job);
      final room = session.current = _Room();
      final encrypted = await delivery.prepare(job);
      room.encrypted = false;
      for (final captured in [unavailable!, encrypted!]) {
        expect(captured.job.encrypted, isTrue);
        expect(
          await delivery.deliver(
            captured,
            kind: DeliveryKind.message,
            isClosed: () => false,
            send: (_) async => fail('unexpected plaintext delivery'),
          ),
          isNull,
        );
      }
    },
  );

  test(
    'retry rejects a different conversation before touching the SDK',
    () async {
      final service = MatrixMessaging(_Session(), '!a:test');
      final l = lookupAppLocalizations(const Locale('en'));
      expect(await service.retry(_Message(), l), isFalse);
    },
  );
}
