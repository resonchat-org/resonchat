// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/room/matrix/members_page.dart';

class _Database extends Fake implements mx.DatabaseApi {}

class _Blocks extends Fake implements MatrixBlocks {
  @override
  bool contains(String? id) => false;
}

class _Session extends Fake implements MatrixSession {
  _Session(this.client);
  @override
  final mx.Client client;
  @override
  final blocks = _Blocks();
  @override
  Stream<void> get roomChanges => const Stream.empty();
}

class _Room extends mx.Room {
  _Room(mx.Client client)
    : super(id: const mx.RoomId('!room:test'), client: client);
  bool manage = true;
  @override
  bool get canKick => manage;
  @override
  bool get canInvite => manage;
  @override
  bool get canBan => manage;
  @override
  mx.PowerLevel get ownPowerLevel => mx.PowerLevel.admin;
  @override
  List<mx.User> getParticipants([List<mx.Membership> filter = const []]) => [
    for (final kind in filter)
      mx.User(
        mx.UserId('@${kind.name}:test'),
        room: this,
        displayName: kind.name,
        membership: kind.name,
      ),
  ];
  @override
  Future<List<mx.User>> requestParticipants([
    List<mx.Membership> filter = const [],
    bool suppressWarning = false,
    bool? cache,
    bool enforceFetchFromServer = false,
  ]) async => getParticipants(filter);
}

void main() {
  testWidgets(
    'sidebar and profile expose the same actionable membership states',
    (tester) async {
      final client = mx.Client(
        'members',
        httpClient: mx.FakeMatrixApi(),
        database: _Database(),
      );
      final session = _Session(client);
      final room = _Room(client);
      Future<void> show(bool compact) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 260,
                child: MatrixMembers(
                  session,
                  room,
                  key: ValueKey(compact),
                  embedded: true,
                  compact: compact,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      for (final compact in [true, false]) {
        await show(compact);
        final l = tester.element(find.byType(MatrixMembers)).l10n;
        expect(find.text('knock'), findsOneWidget);
        expect(find.text('invite'), findsOneWidget);
        expect(find.text('ban'), findsOneWidget);
        await tester.tap(find.text('knock'));
        await tester.pumpAndSettle();
        expect(find.text(l.accept), findsOneWidget);
        expect(find.text(l.decline), findsOneWidget);
        await tester.tapAt(const Offset(1, 1));
        await tester.pumpAndSettle();
      }
      room.manage = false;
      await show(true);
      expect(find.text('knock'), findsNothing);
      expect(find.text('ban'), findsNothing);
      expect(find.text('invite'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await client.dispose();
    },
  );
}
