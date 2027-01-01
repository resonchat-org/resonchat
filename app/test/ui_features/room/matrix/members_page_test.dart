// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/layout/section_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/avatar/presence_status_dot.dart';
import 'package:resonchat/ui_features/chat/matrix/room_presentation.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/room/matrix/members_page.dart';
import 'package:resonchat/ui_features/room/matrix/permissions.dart';
import 'package:resonchat/ui_features/room/member_grid.dart';

import '../../../protocols/matrix/session_fixture.dart';

class _Database extends Fake implements mx.DatabaseApi {
  @override
  Future<mx.CachedPresence?> getPresence(mx.UserId userId) async => null;
}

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
  final Stream<void> roomChanges = Stream<void>.multi(
    (_) {},
    isBroadcast: true,
  );
}

class _Room extends mx.Room {
  _Room(mx.Client client)
    : super(id: const mx.RoomId('!room:test'), client: client);
  bool manage = true;
  int requests = 0;
  @override
  mx.User unsafeGetUserFromMemoryOrFallback(mx.UserId mxID) =>
      mx.User(mxID, room: this, displayName: 'Pat');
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
    if (filter.contains(mx.Membership.invite))
      mx.User(
        const mx.UserId('@guest:test'),
        room: this,
        displayName: 'Guest',
        membership: 'invite',
      ),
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
  ]) async {
    requests++;
    return getParticipants(filter);
  }
}

void main() {
  test('the invitation shortcut follows Matrix invite permissions', () {
    final client = mx.Client(
      'invite',
      httpClient: mx.FakeMatrixApi(),
      database: _Database(),
    );
    final room = _Room(client);
    final presentation = MatrixRoomPresentation(_Session(client), room);
    expect(presentation.invite, isNotNull);
    room.manage = false;
    expect(presentation.invite, isNull);
  });

  testWidgets(
    'power editor keeps invalid input open and accepts the upper bound',
    (tester) async {
      int? result;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await editMatrixPowerLevel(
                    context,
                    'Invite',
                    current: 5,
                    limit: 50,
                  );
                },
                child: const Text('Power'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Power'));
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(TextFormField)).l10n;
      expect(find.text('5'), findsOneWidget);
      for (final text in ['51', '-1', 'abc']) {
        await tester.enterText(find.byType(TextFormField), text);
        await tester.tap(find.text(l.save));
        await tester.pumpAndSettle();
        expect(find.byType(TextFormField), findsOneWidget);
        expect(find.text(l.matrixLevelRange('0 – 50')), findsOneWidget);
        expect(result, isNull);
      }
      await tester.enterText(find.byType(TextFormField), '50');
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(result, 50);
    },
  );

  testWidgets('permissions expansion survives leaving the actions pane', (
    tester,
  ) async {
    final room = _Room(
      mx.Client(
        'permissions',
        httpClient: mx.FakeMatrixApi(),
        database: _Database(),
      ),
    );
    applyMatrixState(
      room,
      mx.Event(
        room: room,
        type: mx.EventTypes.RoomPowerLevels,
        stateKey: '',
        senderId: const mx.UserId('@admin:test'),
        content: {'invite': 0},
        eventId: const mx.EventId(r'$levels'),
        originServerTs: DateTime.utc(2026),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SectionLayout(
            sections: [
              PageSection('Details', Icons.info, const SizedBox()),
              PageSection(
                'Actions',
                Icons.settings,
                RoomPermissions(room, (fn) => fn(), busy: true),
              ),
            ],
          ),
        ),
      ),
    );
    for (final target in [
      find.text('Actions'),
      find.byType(ExpansionTile),
      find.text('Details'),
      find.text('Actions'),
    ]) {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    expect(
      find.text(
        tester.element(find.byType(ExpansionTile)).l10n.matrixLevelHint,
      ),
      findsOneWidget,
    );
  });
  for (final dark in [false, true]) {
    testWidgets(
      'Matrix fallback avatar mentions the sender and outgoing avatars stay on the right (dark: $dark)',
      (tester) async {
        final client = mx.Client(
          'avatar',
          httpClient: mx.FakeMatrixApi(),
          database: _Database(),
        );
        final room = MatrixRoomPresentation(_Session(client), _Room(client));
        final sender = room.memberIdentity('@pat:test')!;
        String? mentioned;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(dark ? 1080 : 320, 640);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ProviderScope(
              child: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(1.3),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: Column(
                    children: [
                      MessageBubble(
                        text: 'Hello',
                        time: DateTime(2026),
                        side: BubbleSide.incoming,
                        senderName: sender.name,
                        leadingAvatar: sender.avatar(),
                        onAvatarTap: () => mentioned = sender.address,
                      ),
                      MessageBubble(
                        text: 'Hi',
                        time: DateTime(2026),
                        side: BubbleSide.outgoing,
                        leadingAvatar: const InitialAvatar(
                          title: 'Me',
                          address: '@me:test',
                          radius: 18,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getSemantics(find.text('P')).label, sender.name);
        await tester.tap(find.text('P'));
        expect(mentioned, '@pat:test');
        expect(
          tester.getCenter(find.text('M')).dx,
          greaterThan(tester.getCenter(find.text('Hi')).dx),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await client.dispose();
      },
    );
  }

  testWidgets(
    'sidebar and profile expose the same actionable membership states',
    (tester) async {
      final client = mx.Client(
        'members',
        httpClient: mx.FakeMatrixApi(),
        database: _Database(),
      );
      final session = _Session(client);
      var room = _Room(client);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      Future<void> show(bool compact) async {
        tester.view.physicalSize = Size(compact ? 1200 : 360, 900);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: compact ? AppThemeTokens.light() : AppThemeTokens.dark(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: SizedBox(
                  width: 260,
                  child: MatrixMembers(
                    session,
                    room,
                    embedded: true,
                    compact: compact,
                  ),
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
        expect(find.text('@knock:test'), findsNothing);
        expect(
          find.byType(MemberGridCell),
          compact ? findsNothing : findsWidgets,
        );
        if (!compact) {
          expect(
            tester.getTopLeft(find.text('Guest')).dy,
            tester.getTopLeft(find.text('invite')).dy,
          );
        }
        final dot = find.byType(PresenceStatusDot);
        if (compact) {
          expect(tester.widget<PresenceStatusDot>(dot).show, isNull);
          client.onPresenceChanged.add(
            mx.CachedPresence.fromJson({
              'user_id': '@join:test',
              'presence': 'online',
            }),
          );
          await tester.pumpAndSettle();
        }
        expect(tester.widget<PresenceStatusDot>(dot).show, isNotNull);
        final mouse = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await mouse.addPointer();
        final knock = tester.getCenter(find.text('knock'));
        await mouse.moveTo(knock);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        final label = find.text('knock\n@knock:test', findRichText: true);
        expect(label, findsOneWidget);
        final row = find.ancestor(of: label, matching: find.byType(Row)).first;
        final photo = find.descendant(
          of: row,
          matching: find.byType(MatrixAvatar),
        );
        expect(
          tester.getTopRight(photo).dx,
          lessThan(tester.getTopLeft(label).dx),
        );
        expect(tester.getSize(photo), const Size.square(48));
        final tooltip = TooltipTheme.of(tester.element(label));
        final spans =
            (tester.widget<Text>(find.text('knock\n@knock:test')).textSpan!
                    as TextSpan)
                .children!;
        expect(
          spans.first.style!.fontSize,
          greaterThan(tooltip.textStyle!.fontSize!),
        );
        expect(spans.last.style?.fontSize, isNull);
        expect(
          find.ancestor(
            of: label,
            matching: find.byWidgetPredicate(
              (w) => w is DecoratedBox && w.decoration == tooltip.decoration,
            ),
          ),
          findsOneWidget,
        );
        expect(
          DefaultTextStyle.of(tester.element(label)).style.color,
          tooltip.textStyle!.color,
        );
        await mouse.down(knock);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(label, findsNothing);
        expect(find.text(l.roomModeration), findsNothing);
        expect(find.text(l.roomAdministration), findsOneWidget);
        expect(find.text(l.accept), findsOneWidget);
        expect(find.text(l.decline), findsOneWidget);
        await mouse.removePointer();
        await tester.tapAt(const Offset(1, 1));
        await tester.pumpAndSettle();
        await tester.longPress(find.text('join'));
        await tester.pumpAndSettle();
        expect(find.text(l.roomModeration), findsNothing);
        expect(find.text(l.roomAdministration), findsOneWidget);
        expect(find.text(l.privateChat), findsOneWidget);
        expect(find.text(l.removeMember), findsOneWidget);
        expect(find.text(l.banFromRoom), findsOneWidget);
        await tester.tapAt(const Offset(1, 1));
        await tester.pumpAndSettle();
      }
      expect(room.requests, 1);
      room = _Room(client);
      await show(false);
      expect(room.requests, 1);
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
