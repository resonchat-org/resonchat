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
  @override
  Future<void> acceptSubscription(JID peer) =>
      db.contactsDao.resolveRequest(peer.toBare().toString(), outgoing: false);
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
  late final xmpp = _Service(db);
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
    Future<void> checkBanner(WidgetTester tester) async {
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
      final roster = DriftRosterStateManager(hub.session('b')!.db)
        ..register((_) {});
      const locale = Locale('zh');
      final l10n = lookupAppLocalizations(locale);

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
                  textScaler: const TextScaler.linear(1.3),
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
      expect(find.textContaining('拒绝消息'), findsNothing);

      final db = hub.session('b')!.db;
      await db.contactsDao.addIncomingRequest('Alice@example.org');
      await tester.pumpAndSettle();
      expect(find.text(l10n.subscriptionBannerIncoming), findsOneWidget);
      await tester.tap(find.text(l10n.accept));
      await tester.pumpAndSettle();
      expect(
        await db.contactsDao.hasIncomingSubscriptionRequest(
          'Alice@example.org',
        ),
        isFalse,
      );
      expect(find.text(l10n.subscriptionBannerAccepted), findsOneWidget);

      await open('a', 'ALICE@example.org/laptop');
      expect(find.text(l10n.subscriptionBannerNone), findsNothing);
      expect(find.text(l10n.addContact), findsNothing);

      await open('b', 'carol@EXAMPLE.ORG/laptop');
      expect(find.text(l10n.subscriptionBannerNone), findsNothing);
      expect(find.text(l10n.addContact), findsNothing);

      await open('a', 'carol@EXAMPLE.ORG/laptop');
      expect(find.text(l10n.subscriptionBannerNone), findsOneWidget);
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

      // Let Drift release the watched queries before closing the databases.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }

    testWidgets(
      'the banner follows the account and bare JID at $width dp',
      checkBanner,
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }
}
