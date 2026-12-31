// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/muc/channel_discovery.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';
import 'package:resonchat/ui_features/room/xmpp/channel_discovery_page.dart';
import 'package:resonchat/ui_features/room/xmpp/directory_viewmodel.dart';

class _Prefs extends Fake implements GlobalDatabase, PreferencesDao {
  @override
  PreferencesDao get preferencesDao => this;
  @override
  Future<String?> getString(String key) async => 'local_server';
}

class _Setup extends Fake implements RoomSetupViewModel {
  final pending = Completer<({String? key, Object? error})>();
  var calls = 0;
  @override
  Future<({String? key, Object? error})> join(
    String accountId,
    String address,
    String nick, {
    String? title,
  }) {
    calls++;
    return pending.future;
  }
}

class _Session extends Fake implements XmppSession {
  @override
  StoredAccount account = const StoredAccount(
    id: 'work',
    config: XmppConfig('work@example.org', '', null),
  );
}

void main() {
  for (final compact in [true, false]) {
    testWidgets(
      'directory failure offers retry without automatic resubmission, compact=$compact',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = compact
            ? const Size(340, 590)
            : const Size(980, 730);
        addTearDown(tester.view.reset);
        installGlobalDatabase(_Prefs());
        final setup = _Setup();
        var attempts = 0;
        const search = (
          accountId: 'work',
          method: ChannelDiscoveryMethod.localServer,
          query: '',
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              roomSetupProvider.overrideWithValue(setup),
              xmppDirectoryProvider(search).overrideWith((ref) async {
                if (++attempts == 1) throw StateError('offline');
                return const [
                  PublicChannel(
                    address: 'test@rooms.example.org',
                    name: 'Community',
                    description: 'Welcome to the community',
                    language: 'en',
                    numberOfUsers: 123,
                  ),
                ];
              }),
            ],
            child: MaterialApp(
              theme: compact ? AppThemeTokens.light() : AppThemeTokens.dark(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(compact ? 1.5 : 1)),
                child: child!,
              ),
              home: Scaffold(body: XmppDirectory(_Session())),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 3));
        final l = tester.element(find.byType(XmppDirectory)).l10n;
        expect(attempts, 1);
        expect(find.text(l.noChannelsFound), findsNothing);
        await tester.tap(find.text(l.retry));
        await tester.pumpAndSettle();
        expect(attempts, 2);
        final row = find.text('Community');
        expect(row, findsOneWidget);
        await tester.tap(row);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, l.join));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text(l.joining), findsNothing);
        await tester.tap(row);
        await tester.pump();
        expect(find.widgetWithText(FilledButton, l.join), findsNothing);
        expect(setup.calls, 1);
        setup.pending.complete((key: null, error: null));
        await tester.pumpAndSettle();
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text(l.noAccountReady), findsOneWidget);
      },
    );
  }
}
