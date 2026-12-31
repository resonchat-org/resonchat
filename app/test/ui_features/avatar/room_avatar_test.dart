// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/presence/contact_presence.dart';
import 'package:resonchat/media/image.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/room_membership.dart';
import 'package:resonchat/protocols/xmpp/rooms.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/avatar_circle.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar_provider.dart';
import 'package:resonchat/ui_features/avatar/presence_status_dot.dart';
import 'package:resonchat/ui_features/avatar/room_avatar.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar_provider.dart';

import '../../protocols/matrix/session_fixture.dart';

const _chat = ChatRef(accountId: 'x', conversationId: 'room@example.org');

Occupant _member(String nick, [String? jid]) => Occupant(
  nick: nick,
  realJid: jid,
  affiliation: 'member',
  role: 'participant',
);

class _Service extends Fake implements XmppService, RoomMembership {
  @override
  RoomMembership get membership => this;
  final live = StreamController<GroupChat?>.broadcast();
  List<Occupant> saved = [];
  @override
  Set<String> blockedJids = {'blocked@example.org'};
  @override
  List<Occupant> savedMembers(String roomJid) => saved;
  @override
  Stream<GroupChat?> occupants(String roomJid) {
    expect(roomJid, _chat.conversationId);
    return live.stream;
  }
}

class _Xmpp extends Fake implements XmppSession {
  @override
  late final rooms = XmppRooms(this);
  @override
  final _Service xmpp = _Service();
}

class _Database extends Fake implements mx.DatabaseApi {}

class _Blocks extends Fake implements MatrixBlocks {
  @override
  final Set<String> users = {'@ignored:test'};
}

class _MatrixAccount extends Fake implements MatrixSession {}

class _Matrix extends Fake implements MatrixSession {
  @override
  final client = mx.Client('avatars', database: _Database());
  @override
  final _Blocks blocks = _Blocks();
  @override
  late final rooms = MatrixRooms(this);
  @override
  Stream<void> get roomChanges => refreshes.stream;
  final refreshes = StreamController<void>.broadcast();
  late final group = mx.Room(
    id: const mx.RoomId('!group:test'),
    client: client,
  );
  @override
  mx.Room? room(String id) => group.id == id ? group : null;

  void member(String id, String membership, [String? photo, String? name]) {
    applyMatrixState(
      group,
      mx.User(
        mx.UserId('@$id:test'),
        room: group,
        membership: membership,
        displayName: name,
        avatarUrl: photo == null ? null : 'mxc://example.org/$photo',
      ),
    );
  }
}

void main() {
  testWidgets('Matrix shows an offline dot only while the DM has a peer', (
    tester,
  ) async {
    final session = _MatrixAccount();
    const chat = ChatRef(accountId: 'm', conversationId: '!group:test');
    for (final peer in [const ContactPresence(show: null), null]) {
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(peer),
          overrides: [
            accountSessionProvider.overrideWith((ref, id) => session),
            matrixRoomAvatarProvider.overrideWith(
              (ref, key) => Stream.value(null),
            ),
            contactPresenceProvider.overrideWith(
              (ref, key) => Stream.value(peer),
            ),
          ],
          child: MaterialApp(
            home: Center(
              child: ChatAvatar(chat, isGroup: false, showPresence: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(PresenceStatusDot),
        peer == null ? findsNothing : findsOneWidget,
      );
    }
  });

  for (final desktop in [false, true]) {
    testWidgets(
      'room layouts adapt to the visible roster (desktop: $desktop)',
      (tester) async {
        final session = _Xmpp();
        final service = session.xmpp;
        addTearDown(service.live.close);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 1100 : 320, 620);
        addTearDown(tester.view.reset);
        final theme = desktop ? AppThemeTokens.dark() : AppThemeTokens.light();
        final radius = desktop ? 16.0 : 24.0;
        final requests = <XmppAvatarKey>[];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accountSessionProvider.overrideWith((ref, id) => session),
              xmppAvatarProvider.overrideWith((ref, key) {
                requests.add(key);
                return Stream.value(null);
              }),
            ],
            child: MaterialApp(
              theme: theme,
              home: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(1.3),
                  disableAnimations: true,
                ),
                child: Center(
                  child: ChatAvatar(
                    _chat,
                    isGroup: true,
                    radius: radius,
                    hero: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final group = find.byIcon(Icons.group_rounded);
        final people = find.byType(InitialAvatar);
        expect(group, findsOneWidget);
        expect(
          tester.getSize(find.byType(AvatarCircle)),
          Size.square(radius * 2),
        );
        expect(tester.widget<Hero>(find.byType(Hero)).tag, (
          _chat.accountId,
          _chat.conversationId,
        ));

        Future<void> update(int count) async {
          service.live.add(
            GroupChat(
              roomJid: _chat.conversationId,
              nick: 'me',
              occupants: [for (var i = 0; i < count; i++) _member('person$i')],
            ),
          );
          await tester.pumpAndSettle();
        }

        await update(1);
        expect(group, findsOneWidget);
        expect(requests, [(accountId: 'x', jid: _chat.conversationId)]);
        await update(2);
        expect(people, findsNWidgets(2));
        expect(
          tester.getCenter(people.first).dy,
          tester.getCenter(people.last).dy,
        );
        expect(find.text('P'), findsNWidgets(2));
        final first = tester.widget<InitialAvatar>(people.first);
        expect(
          tester.widget<Text>(find.text('P').first).style?.color,
          tintFor(first.address, Colors.transparent),
        );
        await update(3);
        expect(people, findsNWidgets(3));
        final left = tester.getCenter(people.first);
        final upper = tester.getCenter(people.at(1));
        final lower = tester.getCenter(people.last);
        expect(left.dx, lessThan(upper.dx));
        expect(upper.dx, lower.dx);
        expect(left.dy, inExclusiveRange(upper.dy, lower.dy));
        await update(25);
        expect(people, findsNWidgets(4));
        final centers = List.generate(4, (i) => tester.getCenter(people.at(i)));
        expect(centers.toSet(), hasLength(4));
        expect(centers.map((c) => c.dx).toSet(), hasLength(2));
        expect(centers.map((c) => c.dy).toSet(), hasLength(2));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(service.live.hasListener, isFalse);
      },
    );
  }

  testWidgets(
    'a published room photo takes precedence, removal restores cached members',
    (tester) async {
      final session = _Xmpp();
      final service = session.xmpp;
      addTearDown(service.live.close);
      service.saved = [
        _member('blocked', 'blocked@example.org'),
        _member('known', 'known@example.org'),
        _member('alias', 'known@example.org'),
        _member('anonymous'),
      ];
      final photos = StreamController<Uint8List?>();
      addTearDown(photos.close);
      final bytes = img.encodePng(img.Image(width: 3, height: 5));
      final requests = <String>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountSessionProvider.overrideWith((ref, id) => session),
            xmppAvatarProvider.overrideWith((ref, key) {
              expect(key.accountId, 'x');
              if (key.jid == _chat.conversationId) return photos.stream;
              requests.add(key.jid);
              return Stream.value(
                key.jid == 'known@example.org' ? bytes : null,
              );
            }),
          ],
          child: MaterialApp(
            home: Center(child: ChatAvatar(_chat, isGroup: true)),
          ),
        ),
      );
      await tester.runAsync(
        () => precacheImage(
          DisplayImage(bytes, const Size.square(132), cover: true),
          tester.element(find.byType(ChatAvatar)),
        ),
      );
      photos.add(bytes);
      await tester.pumpAndSettle();
      expect(find.byType(RoomAvatarMosaic), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(service.live.hasListener, isFalse);
      expect(requests, isEmpty);
      photos.add(null);
      await tester.pumpAndSettle();
      expect(
        requests,
        unorderedEquals(['known@example.org', 'room@example.org/anonymous']),
      );
      expect(find.byType(RoomAvatarMosaic), findsOneWidget);
      expect(find.text('A'), findsOneWidget);
      expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.cover);
      photos.add(bytes);
      await tester.pumpAndSettle();
      expect(find.byType(RoomAvatarMosaic), findsNothing);
      expect(service.live.hasListener, isFalse);
    },
  );

  testWidgets(
    'failed room and member images use the mosaic and member initials',
    (tester) async {
      final session = _Xmpp();
      addTearDown(session.xmpp.live.close);
      session.xmpp.saved = [_member('阿青', 'q@example.org'), _member('bob')];
      final bytes = Uint8List.fromList([1, 2, 3]);
      final decoded = Completer<ImageInfo>();
      imageCache.putIfAbsent(
        DisplayImage(bytes, const Size.square(132), cover: true),
        () => OneFrameImageStreamCompleter(decoded.future),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountSessionProvider.overrideWith((ref, id) => session),
            xmppAvatarProvider.overrideWith(
              (ref, key) => Stream.value(
                key.jid == _chat.conversationId ? bytes : Uint8List(0),
              ),
            ),
          ],
          child: MaterialApp(
            home: Center(child: ChatAvatar(_chat, isGroup: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(RoomAvatarMosaic), findsNothing);
      decoded.completeError(const FormatException('invalid image'));
      await tester.pumpAndSettle();
      expect(find.byType(RoomAvatarMosaic), findsOneWidget);
      expect(find.text('阿'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Matrix samples joined room profiles, shares thumbnails and responds to member updates',
    (tester) async {
      final session = _Matrix();
      session.member('left', 'leave', 'old');
      session.member('invited', 'invite', 'guest');
      session.member('ignored', 'join', 'ignored');
      session.member('one', 'join', 'first', '小雨');
      session.member('two', 'join');
      final requests = <String>[];
      const chat = ChatRef(accountId: 'm', conversationId: '!group:test');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountSessionProvider.overrideWith((ref, id) => session),
            matrixRoomAvatarProvider.overrideWith(
              (ref, key) => Stream.value(null),
            ),
            matrixThumbnailProvider.overrideWith((ref, key) async {
              expect(key.session, session);
              requests.add(key.uri.toString());
              return null;
            }),
          ],
          child: MaterialApp(
            home: Row(
              children: [
                ChatAvatar(chat, isGroup: true),
                ChatAvatar(chat, isGroup: true, radius: 48),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, ['mxc://example.org/first']);
      expect(find.text('小'), findsNWidgets(2));
      expect(find.text('T'), findsNWidgets(2));
      session.member('one', 'join', 'updated', 'Alice');
      await tester.pumpAndSettle();
      expect(find.text('A'), findsNWidgets(2));
      expect(requests, [
        'mxc://example.org/first',
        'mxc://example.org/updated',
      ]);
      session.blocks.users.add('@one:test');
      session.refreshes.add(null);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.group_rounded), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
      await session.refreshes.close();
      await session.client.dispose();
    },
  );
}
