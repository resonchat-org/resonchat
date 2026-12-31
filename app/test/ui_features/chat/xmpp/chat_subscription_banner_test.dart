// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart'
    show JID, RosterPushResult, RosterRequestResult, XmppRosterItem;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/contacts.dart';
import 'package:resonchat/protocols/xmpp/roster/roster_state.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/xmpp/chat_subscription_banner.dart';

class _Service extends Fake implements XmppService {
  _Service(this.db);
  final AccountDatabase db;
  static const responseDelay = Duration(seconds: 3);
  final accepted = <String>[];
  final declined = <String>[];
  bool failDecline = false;

  @override
  Future<void> acceptSubscription(JID peer) {
    final bare = peer.toBare().toString();
    accepted.add(bare);
    return db.contactsDao.resolveRequest(bare, outgoing: false);
  }

  @override
  Future<void> rejectSubscription(JID peer) async {
    final bare = peer.toBare().toString();
    declined.add(bare);
    await Future<void>.delayed(responseDelay);
    if (failDecline) throw StateError('Decline failed');
    await db.contactsDao.resolveRequest(bare, outgoing: false);
  }
}

class _Contacts extends XmppContacts {
  _Contacts(super.session);

  bool canAdd = false;
  final attempts = <String>[];

  @override
  Future<OpenChatResult> startChat(String raw) async {
    attempts.add(raw);
    final chat = ChatRef(accountId: session.account.id, conversationId: raw);
    return OpenChatResult(chatKey: chat.key, contactAdded: canAdd);
  }
}

class _Session extends Fake implements XmppSession {
  _Session(String id, String jid)
    : account = StoredAccount(id: id, config: XmppConfig(jid, '', null));

  @override
  final StoredAccount account;
  @override
  final db = AccountDatabase(NativeDatabase.memory());
  @override
  late final _Service xmpp = _Service(db);
  @override
  late final _Contacts contacts = _Contacts(this);
}

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);

  final _sessions = {
    'a': _Session('a', 'Alice@example.org/phone'),
    'b': _Session('b', 'bob@example.org'),
  };

  @override
  _Session? session(String id) => _sessions[id];

  @override
  Iterable<XmppSession> get sessions => _sessions.values;
}

void main() {
  for (final desktop in [false, true]) {
    final width = desktop ? 1024.0 : 360.0;
    final variant = TargetPlatformVariant.only(
      desktop ? TargetPlatform.linux : TargetPlatform.android,
    );
    const locale = Locale('zh');
    final l10n = lookupAppLocalizations(locale);
    final decline = find.widgetWithText(TextButton, l10n.decline);
    final accept = find.widgetWithText(FilledButton, l10n.accept);

    (_Hub, Future<void> Function(String, String)) setUpBanner(
      WidgetTester tester, {
      double textScale = 1.3,
    }) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 720);
      addTearDown(tester.view.reset);
      // Each account has its own in-memory executor.
      final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
      );
      final hub = _Hub();
      installAccountHub(hub);
      addTearDown(hub.dispose);
      for (final session in hub.sessions) {
        addTearDown(session.db.close);
      }
      Future<void> open(String account, String jid) async {
        final chat = ChatRef(accountId: account, conversationId: jid);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: desktop ? AppThemeTokens.dark() : AppThemeTokens.light(),
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(textScale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: NoticePane(
                child: Scaffold(
                  body: ChatSubscriptionBanner(chatJid: chat.key),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      return (hub, open);
    }

    Future<void> closeBanner(WidgetTester tester) async {
      // Let Drift release the watched queries before closing the databases.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }

    Future<void> checkBanner(WidgetTester tester) async {
      final (hub, open) = setUpBanner(tester);
      final roster = DriftRosterStateManager(hub.session('b')!.db)
        ..register((_) {});
      final otherRoster = DriftRosterStateManager(hub.session('a')!.db)
        ..register((_) {});
      await otherRoster.handleRosterFetch(RosterRequestResult([], 'v1'));
      await open('a', 'alice@example.org');
      expect(find.text(l10n.subscriptionBannerNone), findsNothing);
      expect(find.text(l10n.addContact), findsNothing);

      await open('b', 'alice@example.org');
      expect(find.text(l10n.subscriptionBannerNone), findsNothing);
      expect(find.text(l10n.addContact), findsNothing);

      await roster.handleRosterFetch(
        RosterRequestResult(const [
          XmppRosterItem(jid: 'Carol@example.org', subscription: 'both'),
          XmppRosterItem(jid: 'dan@example.org', subscription: 'none'),
        ], null),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.subscriptionBannerNone), findsOneWidget);
      expect(find.text(l10n.addContact), findsOneWidget);
      expect(find.text(l10n.decline), findsNothing);
      expect(find.text(l10n.accept), findsNothing);
      expect(find.textContaining('拒绝消息'), findsNothing);

      final db = hub.session('b')!.db;
      await db.contactsDao.addIncomingRequest('Alice@example.org');
      await tester.pumpAndSettle();
      expect(find.text(l10n.subscriptionBannerIncoming), findsOneWidget);
      expect(find.text(l10n.decline), findsOneWidget);
      await tester.tap(find.text(l10n.accept));
      await tester.pumpAndSettle();
      expect(
        await db.contactsDao.hasIncomingSubscriptionRequest(
          'Alice@example.org',
        ),
        isFalse,
      );
      expect(find.text(l10n.subscriptionBannerAccepted), findsOneWidget);
      expect(find.text(l10n.decline), findsNothing);
      expect(hub.session('b')!.xmpp.declined, isEmpty);

      await open('a', 'ALICE@example.org/laptop');
      expect(find.text(l10n.subscriptionBannerNone), findsNothing);
      expect(find.text(l10n.addContact), findsNothing);

      await db.contactsDao.addIncomingRequest('carol@example.org');
      await open('b', 'carol@EXAMPLE.ORG/laptop');
      expect(find.text(l10n.subscriptionBannerNone), findsNothing);
      expect(find.text(l10n.addContact), findsNothing);
      expect(find.text(l10n.decline), findsNothing);
      expect(find.text(l10n.accept), findsNothing);

      await open('a', 'carol@EXAMPLE.ORG/laptop');
      expect(find.text(l10n.subscriptionBannerNone), findsOneWidget);
      expect(find.text(l10n.decline), findsNothing);
      expect(find.text(l10n.accept), findsNothing);
      final contacts = hub.session('a')!.contacts;
      await tester.tap(find.text(l10n.addContact));
      await tester.pumpAndSettle();
      expect(find.text(l10n.contactAddFailed), findsOneWidget);
      expect(find.text(l10n.addContact), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text(l10n.retry), findsOneWidget);
      contacts.canAdd = true;
      await tester.tap(find.text(desktop ? l10n.addContact : l10n.retry));
      await tester.pumpAndSettle();
      expect(find.text(l10n.contactAddFailed), findsNothing);
      expect(contacts.attempts, ['carol@example.org', 'carol@example.org']);
      expect(hub.session('b')!.contacts.attempts, isEmpty);
      expect(find.text(l10n.subscriptionBannerNone), findsNothing);
      expect(find.text(l10n.addContact), findsNothing);

      contacts.canAdd = false;
      await open('a', 'dave@example.org');
      await tester.tap(find.text(l10n.addContact));
      await tester.pumpAndSettle();
      expect(find.text(l10n.retry), findsOneWidget);

      await open('b', 'Dan@example.org/phone');
      expect(find.text(l10n.retry), findsNothing);
      expect(find.byIcon(Icons.person_add_outlined), findsNothing);
      expect(find.text(l10n.subscriptionNone), findsNothing);
      expect(find.text(l10n.askAgain), findsNothing);

      for (final subscription in ['remove', 'none', 'to', 'from', 'both']) {
        await roster.handleRosterPush(
          RosterPushResult(
            XmppRosterItem(
              jid: 'dan@example.org',
              subscription: subscription,
              ask: subscription == 'none' ? 'subscribe' : null,
            ),
            subscription,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(l10n.addContact),
          subscription == 'remove' ? findsOneWidget : findsNothing,
        );
        expect(find.text(l10n.askAgain), findsNothing);
        expect(find.text(l10n.subscriptionPending), findsNothing);
        expect(find.text(l10n.subscriptionBannerTo), findsNothing);
        expect(find.text(l10n.subscriptionBannerFrom), findsNothing);
      }

      await closeBanner(tester);
    }

    testWidgets(
      'the banner follows the account and bare JID at $width dp',
      checkBanner,
      variant: variant,
    );

    testWidgets(
      'decline is exclusive, retryable and follows new requests at $width dp',
      (tester) async {
        final (hub, open) = setUpBanner(tester, textScale: 2.5);
        final session = hub.session('b')!;
        final service = session.xmpp..failDecline = true;
        final dao = session.db.contactsDao;
        final roster = DriftRosterStateManager(session.db)..register((_) {});
        await roster.handleRosterFetch(RosterRequestResult([], 'v1'));
        const peer = 'erin@example.org';
        await dao.addIncomingRequest(peer);
        await open('b', 'Erin@EXAMPLE.ORG/laptop');

        expect(decline.hitTestable(), findsOneWidget);
        expect(accept.hitTestable(), findsOneWidget);
        if (!desktop) {
          expect(
            tester.getTopLeft(accept).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(decline).dy),
          );
        }
        expect(find.text(l10n.addContact), findsNothing);
        // All three taps arrive before the disabled buttons rebuild.
        await tester.tap(decline);
        await tester.tap(decline);
        await tester.tap(accept);
        await tester.pump();
        expect(tester.widget<TextButton>(decline).onPressed, isNull);
        expect(tester.widget<FilledButton>(accept).onPressed, isNull);
        expect(service.declined, [peer]);
        expect(service.accepted, isEmpty);

        await tester.pump(_Service.responseDelay);
        await tester.pumpAndSettle();
        expect(find.text(l10n.operationFailed), findsOneWidget);
        expect(await dao.hasIncomingSubscriptionRequest(peer), isTrue);
        expect(find.text(l10n.subscriptionBannerIncoming), findsOneWidget);
        expect(tester.widget<TextButton>(decline).onPressed, isNotNull);
        expect(tester.widget<FilledButton>(accept).onPressed, isNotNull);

        Future<void> declineSuccessfully() async {
          await tester.tap(decline);
          await tester.pump(_Service.responseDelay);
          await tester.pumpAndSettle();
          expect(await dao.hasIncomingSubscriptionRequest(peer), isFalse);
          expect(find.text(l10n.operationFailed), findsNothing);
          expect(find.text(l10n.subscriptionBannerAccepted), findsNothing);
          expect(find.text(l10n.subscriptionBannerNone), findsOneWidget);
          expect(find.text(l10n.addContact), findsOneWidget);
          expect(decline, findsNothing);
          expect(accept, findsNothing);
          expect(service.accepted, isEmpty);
          expect(session.contacts.attempts, isEmpty);
        }

        service.failDecline = false;
        await declineSuccessfully();
        // A new request in the same chat must not stay dismissed.
        await dao.addIncomingRequest(peer);
        await tester.pumpAndSettle();
        await declineSuccessfully();
        expect(service.declined, [peer, peer, peer]);
        await closeBanner(tester);
      },
      variant: variant,
    );

    testWidgets(
      'late decline results stay with the original account at $width dp',
      (tester) async {
        final (hub, open) = setUpBanner(tester);
        const peer = 'erin@example.org';
        final first = hub.session('a')!;
        final second = hub.session('b')!;
        await first.db.contactsDao.addIncomingRequest(peer);
        await second.db.contactsDao.addIncomingRequest(peer);
        for (final fail in [true, false]) {
          first.xmpp.failDecline = fail;
          await open('a', peer);
          await tester.tap(find.text(l10n.decline));
          await tester.pump();
          await open('b', peer);
          await tester.pump(_Service.responseDelay);
          await tester.pumpAndSettle();

          expect(
            await first.db.contactsDao.hasIncomingSubscriptionRequest(peer),
            fail,
          );
          expect(
            await second.db.contactsDao.hasIncomingSubscriptionRequest(peer),
            isTrue,
          );
          expect(find.text(l10n.operationFailed), findsNothing);
          expect(find.text(l10n.subscriptionBannerAccepted), findsNothing);
          expect(find.text(l10n.subscriptionBannerIncoming), findsOneWidget);
          expect(tester.widget<TextButton>(decline).onPressed, isNotNull);
          expect(tester.widget<FilledButton>(accept).onPressed, isNotNull);
          expect(second.xmpp.declined, isEmpty);
          expect(second.xmpp.accepted, isEmpty);
          expect(second.contacts.attempts, isEmpty);
        }
        expect(first.xmpp.declined, [peer, peer]);
        await closeBanner(tester);
      },
      variant: variant,
    );
  }
}
