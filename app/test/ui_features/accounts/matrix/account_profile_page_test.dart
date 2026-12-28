// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_identity_editor.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_devices.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_page.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_viewmodel.dart';
import 'package:resonchat/ui_features/contacts/blocked_contacts_page.dart';
import 'package:resonchat/ui_features/profile/profile_scaffold.dart';

class _Client extends Fake implements mx.Client {
  @override
  bool isLogged() => true;
  @override
  Uri get homeserver => Uri.https('example.org');
  @override
  mx.DeviceId? get deviceID => null;
  @override
  mx.UserId get userID => const mx.UserId('@me:example.org');
  @override
  Map<String, mx.DeviceKeysList> get userDeviceKeys => {};
  @override
  List<mx.UserId> get ignoredUsers => [const mx.UserId('@other:example.org')];
}

class _Session extends Fake implements MatrixSession {
  @override
  final client = _Client();
  @override
  final account = const StoredAccount(
    id: 'm',
    config: MatrixConfig('@me:example.org'),
  );
  @override
  Stream<void> get roomChanges => const Stream.empty();
  @override
  Iterable<Never> get pendingVerifications => const [];
  @override
  late final blocks = MatrixBlocks(this);
}

class _Hub extends Fake implements AccountHub {
  _Hub(this.sessionValue);
  final _Session sessionValue;
  @override
  List<StoredAccount> get accounts => [sessionValue.account];
}

class _Profile extends MatrixAccountProfileViewModel {
  _Profile(super.session);
  @override
  Future<MatrixIdentity> build() async => (name: 'Me', avatar: null);
}

void main() {
  for (final desktop in [true, false]) {
    testWidgets(
      'Matrix account sections and blocked contacts (desktop $desktop)',
      (tester) async {
        final session = _Session();
        await tester.binding.setSurfaceSize(
          desktop ? const Size(1200, 860) : const Size(340, 720),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        const profile = MatrixAccountProfilePage(accountId: 'm');
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accountHubProvider.overrideWithValue(_Hub(session)),
              accountSessionProvider.overrideWith(
                (ref, id) => id == 'm' ? session : null,
              ),
              matrixAccountProfileProvider(session)
                  .overrideWith(() => _Profile(session)),
            ],
            child: MaterialApp(
              theme: desktop ? AppThemeTokens.dark() : AppThemeTokens.light(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(desktop ? 1 : 1.3)),
                child: ShellOverlay(
                  child: desktop ? DesktopWindows(child: child!) : child!,
                ),
              ),
              home: desktop ? const Scaffold() : profile,
            ),
          ),
        );
        if (desktop) {
          tester
              .state<DesktopWindowsState>(find.byType(DesktopWindows))
              .showTask(DesktopTask.accountProfile, (_) => profile);
        }
        await tester.pumpAndSettle();
        final l = tester.element(find.byType(ProfileScaffold)).l10n;
        expect(
          tester
              .widget<ProfileScaffold>(find.byType(ProfileScaffold))
              .sections
              .map((s) => s.title),
          [l.account, l.actions, l.encryption, l.devices],
        );
        expect(find.byType(AccountIdentityCard), findsOneWidget);
        if (desktop) {
          await tester.tap(find.text(l.devices));
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<MatrixAccountDevices>(find.byType(MatrixAccountDevices))
                .session,
            same(session),
          );
          await tester.tap(find.text(l.encryption));
          await tester.pumpAndSettle();
          expect(find.text(l.matrixRecovery), findsOneWidget);
          await tester.tap(find.text(l.actions));
          await tester.pumpAndSettle();
        }
        expect(find.text(l.matrixCreateGroup), findsNothing);
        expect(find.text(l.createPublicChannel), findsNothing);
        expect(find.byIcon(Icons.link), findsNothing);
        if (!desktop) {
          await tester.scrollUntilVisible(
            find.byType(BlockedContactsTile),
            240,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.ensureVisible(find.byType(BlockedContactsTile));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l.blockedContacts));
        await tester.pumpAndSettle();
        expect(find.byType(BlockedContactsPage), findsOneWidget);
        expect(find.text('@other:example.org'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
