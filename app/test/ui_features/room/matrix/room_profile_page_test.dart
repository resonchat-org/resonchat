// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/conversations.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/profile/chat_profile_sections.dart';
import 'package:resonchat/ui_features/room/matrix/room_profile_page.dart';
import 'package:resonchat/ui_features/settings/wallpaper_settings.dart';

class _Database extends Fake implements mx.DatabaseApi {}

class _Session extends Fake implements MatrixSession {
  @override
  final account = const StoredAccount(
    id: 'm',
    config: MatrixConfig('@alice:example.org'),
  );
  @override
  final client = mx.Client('profile', database: _Database());
  @override
  late final rooms = MatrixRooms(this);
  @override
  late final conversations = MatrixConversations(this);
  @override
  Stream<void> get roomChanges => const Stream.empty();
  late final current = mx.Room(
    id: const mx.RoomId('!room:example.org'),
    client: client,
  );
  @override
  mx.Room? room(String id) => current;
}

void main() {
  testWidgets('Matrix details offer notifications without chat appearance', (
    tester,
  ) async {
    final hub = AccountHub(protocols: []);
    installAccountHub(hub);
    addTearDown(hub.dispose);
    final session = _Session();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(440, 1400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MatrixRoomProfilePage(session, roomId: session.current.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l = tester.element(find.byType(MatrixRoomProfilePage)).l10n;
    expect(find.byType(ChatNotifySection), findsOneWidget);
    expect(find.text(l.appearance), findsNothing);
    expect(find.text(l.appearanceBackground), findsNothing);
    expect(find.byType(WallpaperSetting), findsNothing);
    expect(find.text('Bubble shape'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await session.client.dispose();
  });
}
