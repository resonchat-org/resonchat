// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar_provider.dart';
import 'package:resonchat/ui_features/avatar/presence_status_dot.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar_provider.dart';

class _Offline extends Fake implements XmppService {
  @override
  ConnectionStatus get state => ConnectionStatus.disconnected;
  @override
  Stream<ConnectionStatus> get stateChanges => const Stream.empty();
  @override
  Stream<String> get vcardAvatarUpdates => const Stream.empty();
  @override
  Null get vcard => null;
}

class _Xmpp extends Fake implements XmppSession {
  @override
  late AccountDatabase db;
  @override
  final xmpp = _Offline();
}

class _Matrix extends Fake implements MatrixSession {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'direct member avatars announce one localized or explicit status',
    (tester) async {
      for (final locale in const [Locale('en'), Locale('zh')]) {
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Row(
              children: [
                avatarWithPresence(const SizedBox.expand(), 18, null),
                avatarWithPresence(
                  const SizedBox.expand(),
                  18,
                  PresenceShow.online,
                ),
                avatarWithPresence(
                  const SizedBox.expand(),
                  18,
                  PresenceShow.away,
                  statusLabel: 'Custom status',
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        final l10n = tester.element(find.byType(PresenceStatusDot).first).l10n;
        expect(find.bySemanticsLabel(l10n.presenceOffline), findsOneWidget);
        expect(find.bySemanticsLabel(l10n.presenceOnline), findsOneWidget);
        expect(find.bySemanticsLabel('Custom status'), findsOneWidget);
        expect(find.bySemanticsLabel(l10n.presenceAway), findsNothing);
      }
    },
  );

  testWidgets(
    'presence uses solid dots with white rings and localized semantics without resizing avatars',
    (tester) async {
      const states = [
        (null, Color(0xFF9A9A9A), 'Offline'),
        (PresenceShow.online, Color(0xFF66BF10), 'Online'),
        (PresenceShow.chat, Color(0xFF66BF10), 'Free for chat'),
        (PresenceShow.away, Color(0xFFFF8533), 'Away'),
        (PresenceShow.xa, Color(0xFFE62E00), 'Extended away'),
        (PresenceShow.dnd, Color(0xFFE62E00), 'Do not disturb'),
      ];
      for (final brightness in Brightness.values) {
        for (final highContrast in [false, true]) {
          final theme = ThemeData(brightness: brightness);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                accountSessionProvider.overrideWith((ref, id) => _Xmpp()),
                xmppAvatarProvider.overrideWith(
                  (ref, key) => Stream.value(null),
                ),
              ],
              child: MaterialApp(
                theme: theme,
                themeAnimationDuration: Duration.zero,
                locale: const Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: MediaQuery(
                  data: MediaQueryData(
                    highContrast: highContrast,
                    textScaler: const TextScaler.linear(2),
                  ),
                  child: Row(
                    children: [
                      for (final (show, _, _) in states)
                        ContactAvatar(
                          accountId: 'a',
                          jid: 'pat@example.org',
                          title: 'Pat',
                          radius: 22,
                          showPresence: true,
                          presence: show,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final (index, (_, color, label)) in states.indexed) {
            final avatar = find.byType(ContactAvatar).at(index);
            expect(tester.getSize(avatar), const Size.square(44));
            final dot = find.descendant(
              of: avatar,
              matching: find.byType(PresenceStatusDot),
            );
            final circles = find.descendant(
              of: dot,
              matching: find.byType(DecoratedBox),
            );
            final ring = circles.first;
            final core = circles.last;
            expect(
              tester.widget<DecoratedBox>(ring).decoration,
              const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
            );
            expect(
              tester.widget<DecoratedBox>(core).decoration,
              BoxDecoration(shape: BoxShape.circle, color: color),
            );
            expect(tester.getSize(ring).width, closeTo(44 * 14 / 54, .001));
            expect(tester.getSize(core).width, closeTo(44 * 10 / 54, .001));
            expect(
              tester.getCenter(core),
              offsetMoreOrLessEquals(tester.getCenter(ring)),
            );
            expect(find.bySemanticsLabel(label), findsOneWidget);
          }
        }
      }
    },
  );

  test('initial prefers the display name and falls back to the address', () {
    expect(avatarInitial('  alex Chen', 'zoe@example.org'), 'A');
    expect(avatarInitial('✨小雨', '@alex:test'), '小');
    expect(avatarInitial(' ', '@pat:test'), 'P');
  });

  test(
    'stored thumbnails preserve aspect, original revision and small images',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      for (final (width, height, w, h) in [
        (640, 320, 128, 64),
        (240, 480, 64, 128),
        (32, 16, 32, 16),
      ]) {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(Colors.red, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(width, height);
        final source = await image.toByteData(format: ui.ImageByteFormat.png);
        picture.dispose();
        image.dispose();
        await cacheAvatar(db, 'peer', 'original', source!.buffer.asUint8List());
        final stored = (await db.cacheDao.cachedAvatar('peer'))!;
        expect(stored.revision, 'original');
        final codec = await ui.instantiateImageCodec(stored.bytes);
        final result = (await codec.getNextFrame()).image;
        expect((result.width, result.height), (w, h));
        result.dispose();
        codec.dispose();
      }
    },
  );

  test(
    'offline restart shows stored room photos and hides unverified occupants',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      AccountDatabase open() =>
          AccountDatabase(NativeDatabase(File('${dir.path}/account.db')));
      final source = open();
      const room = 'room@example.org';
      final bytes = Uint8List.fromList([1, 2, 3]);
      await source.cacheDao.storeThumbnail(room, 'old', Uint8List(1));
      await source.cacheDao.storeThumbnail(room, 'new', bytes);
      await source.cacheDao.storeThumbnail('$room/nick', 'stale', bytes);
      await source.roomsDao.saveRoomDescription(room, 'description');
      await source.roomsDao.saveRoomMembers(room, 'members');
      await source.close();

      final session = _Xmpp()..db = open();
      addTearDown(session.db.close);
      final container = ProviderContainer(
        overrides: [accountSessionProvider.overrideWith((ref, id) => session)],
      );
      addTearDown(container.dispose);
      Future<Uint8List?> read(String jid) async {
        final avatar = xmppAvatarProvider((accountId: 'x', jid: jid));
        final subscription = container.listen(avatar.future, (_, _) {});
        try {
          return await subscription.read();
        } finally {
          subscription.close();
        }
      }

      expect(await read(room), bytes);
      expect(await read('$room/nick'), isNull);
      expect(await session.db.roomsDao.roomDescription(room), 'description');
      expect((await session.db.roomsDao.roomMemberBlobs())[room], 'members');
      await session.db.cacheDao.forgetAvatar(room);
      expect(await session.db.cacheDao.cachedAvatar(room), isNull);
    },
  );

  testWidgets(
    'avatar requests retain the owning account and protocol address',
    (tester) async {
      const room = 'group@example.org';
      const matrix = ChatRef(
        accountId: 'm',
        conversationId: '!room:example.org',
      );
      final occupants = <XmppAvatarKey>{};
      final rooms = <ChatRef>{};
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountSessionProvider.overrideWith(
              (ref, id) => id == 'm' ? _Matrix() : _Xmpp(),
            ),
            xmppAvatarProvider.overrideWith((ref, key) {
              occupants.add(key);
              return Stream.value(null);
            }),
            matrixRoomAvatarProvider.overrideWith((ref, key) {
              rooms.add(key);
              return Stream.value(null);
            }),
          ],
          child: MaterialApp(
            home: Row(
              children: [
                for (final id in ['a', 'b'])
                  XmppOccupantAvatar(
                    chatKey: ChatRef(accountId: id, conversationId: room).key,
                    nick: 'Pat',
                  ),
                ChatAvatar(matrix, isGroup: false, title: '小雨'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(occupants, {
        (accountId: 'a', jid: '$room/Pat'),
        (accountId: 'b', jid: '$room/Pat'),
      });
      expect(rooms, {matrix});
      expect(find.text('P'), findsNWidgets(2));
      expect(find.text('小'), findsOneWidget);
      final tint = tintFor('$room/Pat', Colors.transparent);
      expect(tester.widget<Text>(find.text('P').first).style?.color, tint);
      expect(
        tester
            .widget<CircleAvatar>(find.byType(CircleAvatar).first)
            .backgroundColor,
        avatarFill(tint),
      );
    },
  );

  test('initials use the first letter across scripts before falling back to the JID', () {
    for (final (name, expected) in [
      ('Alex Chen', 'A'),
      ('404 Not Found', 'N'),
      ('张三', '张'),
      ('こんにちは', 'こ'),
      ('Привет', 'П'),
      ('العربية', 'ا'),
      ('', 'B'),
    ]) {
      expect(avatarInitial(name, 'bob@x.example'), expected, reason: name);
    }
    expect(avatarInitial('', ''), '?');
  });

  test('avatar tints are opaque and depend on the address', () {
    final bob = tintFor('bob@x.example', Colors.blue);
    expect(bob, tintFor('bob@x.example', Colors.red));
    expect(bob, isNot(tintFor('carol@x.example', Colors.blue)));
    expect(bob.a, 1);
  });
}
