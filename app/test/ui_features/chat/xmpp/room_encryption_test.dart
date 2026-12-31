// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/inbound.dart';
import 'package:resonchat/protocols/xmpp/rooms.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/chat_viewmodel.dart';
import 'package:resonchat/ui_features/profile/xmpp/chat_profile_sections.dart';
import 'package:resonchat/ui_features/security/xmpp/track_presentation.dart';

class _Room extends Fake implements Chat {
  _Room(this.mucPrivateNonAnonymous);
  @override
  final bool mucPrivateNonAnonymous;
  @override
  bool get archived => false;
  @override
  bool get isGroup => true;
}

class _Database extends Fake implements AccountDatabase, ConversationsDao {
  @override
  ConversationsDao get conversationsDao => this;
  final changes = StreamController<({String nick, bool encryptable})>();
  bool enabled = false;
  Track? chosen;
  Completer<void>? write;

  void updatePolicy(bool value) {
    enabled = value;
    changes.add((nick: 'me', encryptable: value));
  }

  @override
  Future<Chat?> getChat(String jid) async => _Room(enabled);
  @override
  Stream<({String nick, bool encryptable})> watchRoomAccess(String jid) =>
      changes.stream;
  @override
  Future<Track?> trackOverride(String chatJid) async => chosen;
  @override
  Future<void> setTrackOverride(String chatJid, Track? track) async {
    await write?.future;
    chosen = track;
  }
}

class _Service extends XmppService {
  final checks = <Track>[];
  final members = Completer<TrackResolution>();

  @override
  Future<TrackResolution> resolveGroupchatTrack({
    required String roomJid,
    required Track requested,
  }) {
    checks.add(requested);
    return members.future;
  }
}

class _Session extends Fake implements XmppSession {
  @override
  final _Database db = _Database();
  @override
  final _Service xmpp = _Service();
  @override
  late final rooms = XmppRooms(this);
  @override
  late final inbound = XmppInbound(this);
}

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);
  final owner = _Session();
  @override
  XmppSession? session(String id) => owner;
  @override
  AccountDatabase database(String id) => owner.db;
}

void main() {
  const room = ChatRef(
    accountId: 'a',
    conversationId: 'room@conference.example.org',
  );
  const locale = Locale('zh');
  final l10n = lookupAppLocalizations(locale);
  for (final width in [360.0, 1024.0]) {
    testWidgets(
      'joined room updates the picker before device checks finish at $width dp',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.reset);
        final hub = _Hub();
        installAccountHub(hub);
        addTearDown(hub.dispose);
        final db = hub.owner.db;
        final showProfile = ValueNotifier(true);
        addTearDown(showProfile.dispose);
        addTearDown(db.changes.close);
        addTearDown(hub.owner.inbound.dispose);
        db.updatePolicy(false);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              globalTrackProvider.overrideWith((ref) => Track.omemo),
              conversationProvider(room.key).overrideWith((ref) => null),
            ],
            child: MaterialApp(
              theme: width < 840
                  ? AppThemeTokens.light()
                  : AppThemeTokens.dark(),
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    ref.watch(chatViewModelProvider(room.key));
                    return ValueListenableBuilder<bool>(
                      valueListenable: showProfile,
                      builder: (_, visible, _) => visible
                          ? ChatEncryptionSection(chatJid: room.key)
                          : const SizedBox.shrink(),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ChatEncryptionSection)),
          listen: false,
        );
        bool enabled() =>
            container.read(chatViewModelProvider(room.key)).mucEncryptable;
        expect(enabled(), isFalse);
        expect(hub.owner.xmpp.checks, isEmpty);
        db.updatePolicy(true);
        await tester.pumpAndSettle();
        expect(enabled(), isTrue);
        expect(hub.owner.xmpp.checks, contains(Track.omemo));
        await tester.tap(
          find.text(
            l10n.thisConversationTrack(Track.omemo.localizedDescription(l10n)),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(
            '${Track.pqOmemo.label}  ${Track.pqOmemo.localizedDescription(l10n)}',
          ),
        );
        await tester.pumpAndSettle();
        expect(db.chosen, Track.pqOmemo);
        expect(hub.owner.xmpp.checks.last, Track.pqOmemo);
        hub.owner.xmpp.members.complete(
          const TrackResolution(track: Track.pqOmemo, blocked: null),
        );
        await tester.pumpAndSettle();
        expect(find.text(l10n.protectedPq), findsOneWidget);
        await tester.tap(
          find.text(
            l10n.thisConversationTrack(
              Track.pqOmemo.localizedDescription(l10n),
            ),
          ),
        );
        await tester.pumpAndSettle();
        db.write = Completer<void>();
        await tester.tap(find.text(l10n.useGlobalDefault(Track.omemo.label)));
        await tester.pumpAndSettle();
        expect(db.chosen, Track.pqOmemo);
        db.updatePolicy(false);
        await tester.pumpAndSettle();
        expect(enabled(), isFalse);
        expect(find.text(l10n.protectedPq), findsNothing);
        showProfile.value = false;
        await tester.pumpAndSettle();
        db.write!.complete();
        await tester.pumpAndSettle();
        expect(db.chosen, isNull);
        expect(
          await container.read(chatTrackProvider(room.key).future),
          Track.omemo,
        );
      },
    );
  }
}
