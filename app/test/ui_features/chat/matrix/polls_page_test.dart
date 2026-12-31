// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/chat/matrix/polls_page.dart';

class _Database extends Fake implements mx.DatabaseApi {
  int reads = 0;
  @override
  Future<List<mx.Event>> getEventList(
    mx.Room room, {
    int start = 0,
    bool onlySending = false,
    int? limit,
  }) async {
    if (++reads == 1) throw StateError('offline');
    return [];
  }
}

class _Session extends Fake implements MatrixSession {
  _Session(this.client);
  @override
  final mx.Client client;
  @override
  late final rooms = MatrixRooms(this);
  @override
  mx.Room room(String id) => client.rooms.single;
}

class _Db extends Fake implements AccountDatabase {}

class _Hub extends Fake implements AccountHub {
  _Hub(this.owner);
  final _Session owner;
  @override
  MatrixSession session(String id) => owner;
  @override
  AccountDatabase database(String id) => _Db();
}

void main() {
  testWidgets('manual poll refresh retries and supersedes a queued update', (
    tester,
  ) async {
    final db = _Database();
    final client = mx.Client('test', database: db);
    final room = mx.Room(id: const mx.RoomId('!room:test'), client: client);
    client.rooms.add(room);
    installAccountHub(_Hub(_Session(client)));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('chat')),
      ),
    );
    final context = tester.element(find.text('chat'));
    final l = context.l10n;
    final closed = openPolls(
      context,
      ChatRef(accountId: 'm', conversationId: room.id).key,
    );
    await tester.pumpAndSettle();
    expect(find.text(l.operationFailed), findsOneWidget);
    client.onTimelineEvent.add(
      mx.Event(
        room: room,
        type: 'm.poll.start',
        eventId: const mx.EventId(r'$poll'),
        senderId: const mx.UserId('@me:test'),
        content: {},
        originServerTs: DateTime.utc(2026),
      ),
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text(l.noPolls), findsOneWidget);
    expect(db.reads, 2);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsOneWidget);
    await closed;
    await client.dispose();
  });
}
