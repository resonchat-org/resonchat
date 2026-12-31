// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/chat/matrix/room_presentation.dart';
import 'package:resonchat/ui_features/room/member_grid.dart';

import '../../../protocols/matrix/session_fixture.dart';

class _Database extends Fake implements mx.DatabaseApi {}

class _Blocks extends Fake implements MatrixBlocks {
  @override
  bool contains(String? id) => id == '@blocked:test';
}

class _Session extends Fake implements MatrixSession {
  @override
  final account = const StoredAccount(
    id: 'm',
    config: MatrixConfig('@me:test'),
  );
  @override
  final blocks = _Blocks();
}

void main() {
  testWidgets(
    'lazy receipts count before profiles arrive and match the read sheet',
    (tester) async {
      final client = mx.Client('reads', database: _Database());
      final room = mx.Room(id: const mx.RoomId('!room:test'), client: client);
      final session = _Session();
      void member(String id, String state) {
        applyMatrixState(
          room,
          mx.User(
            mx.UserId(id),
            room: room,
            membership: state,
            displayName: id,
          ),
        );
      }

      member('@me:test', 'join');
      member('@blocked:test', 'join');
      member('@left:test', 'leave');
      member('@known:test', 'join');
      room.summary.mJoinedMemberCount = 4;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: Text('chat')),
          ),
        ),
      );
      final context = tester.element(find.text('chat'));
      final view = MatrixRoomPresentation(session, room);
      const ignored = {'@me:test', '@left:test', '@blocked:test'};
      expect(view.readSummary(context, ignored).fraction, 0);
      final partial = view.readSummary(context, {...ignored, '@lazy:test'});
      expect(partial.fraction, .5);
      expect(
        view.readSummary(context, {'@lazy:test', '@known:test'}).fraction,
        1,
      );
      partial.showDetails!();
      await tester.pumpAndSettle();
      final cells = tester
          .widgetList<MemberGridCell>(find.byType(MemberGridCell))
          .toList();
      expect(cells, hasLength(2));
      expect(cells.first.name.toLowerCase(), contains('lazy'));
      expect(cells.last.name, '@known:test');
      room.summary.mJoinedMemberCount = 3;
      final complete = MatrixRoomPresentation(session, room);
      expect(complete.readSummary(context, {'@known:test'}).fraction, 1);
      expect(complete.readSummary(context, {'@stale:test'}).fraction, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await client.dispose();
    },
  );
}
