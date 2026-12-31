// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/account_security.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_identity_editor.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_devices.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_page.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_viewmodel.dart';
import 'package:resonchat/ui_features/contacts/blocked_contacts_page.dart';
import 'package:resonchat/ui_features/profile/profile_scaffold.dart';

class _Verification extends Fake implements KeyVerification {
  @override
  mx.UserId get userId => const mx.UserId('@me:example.org');
  @override
  mx.DeviceId get deviceId => const mx.DeviceId('OTHER');
  @override
  KeyVerificationState state = KeyVerificationState.waitingAccept;
}

class _Device extends Fake implements mx.DeviceKeys {
  final started = Completer<KeyVerification>();
  @override
  mx.DeviceId get deviceId => const mx.DeviceId('OTHER');
  @override
  Future<KeyVerification> startVerification() => started.future;
}

class _Client extends Fake implements mx.Client {
  final other = _Device();
  int loads = 0;
  bool failLoad = false;
  @override
  Future<List<mx.Device>> getDevices() async {
    loads++;
    if (failLoad) throw StateError('offline');
    return [
      await getDevice(deviceID),
      mx.Device(
        deviceId: 'OTHER',
        displayName: 'My phone',
        lastSeenIp: '192.0.2.1',
      ),
    ];
  }

  @override
  bool isLogged() => true;
  @override
  Uri get homeserver => Uri.https('example.org');
  @override
  mx.DeviceId get deviceID => const mx.DeviceId('CURRENT');
  @override
  Future<mx.Device> getDevice(mx.DeviceId id) async =>
      mx.Device(deviceId: id, displayName: 'My laptop');
  @override
  mx.UserId get userID => const mx.UserId('@me:example.org');
  @override
  late final Map<String, mx.DeviceKeysList> userDeviceKeys = {
    userID: mx.DeviceKeysList(userID, this, deviceKeys: {'OTHER': other}),
  };
  @override
  List<mx.UserId> get ignoredUsers => [const mx.UserId('@other:example.org')];
}

class _Session extends Fake implements MatrixSession {
  @override
  final _Client client = _Client();
  @override
  late final security = MatrixAccountSecurity(client);
  @override
  final account = const StoredAccount(
    id: 'm',
    config: MatrixConfig('@me:example.org'),
  );
  @override
  Stream<void> get roomChanges => updatesController.stream;
  final updatesController = StreamController<void>.broadcast();
  @override
  final List<KeyVerification> pendingVerifications = [];
  @override
  void trackVerification(KeyVerification request) {
    pendingVerifications.add(request);
    updatesController.add(null);
  }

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

Future<_Session> _openProfile(
  WidgetTester tester, {
  required bool desktop,
}) async {
  final session = _Session();
  addTearDown(session.updatesController.close);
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
  return session;
}

Future<void> _expandDevices(
  WidgetTester tester,
  AppLocalizations l, {
  required bool desktop,
}) async {
  if (desktop) {
    await tester.tap(find.text(l.devices));
    await tester.pumpAndSettle();
  } else {
    await tester.scrollUntilVisible(
      find.byType(MatrixAccountDevices),
      240,
      scrollable: find.byType(Scrollable).first,
    );
  }
  final sessions = find.text(l.matrixSessions);
  await tester.ensureVisible(sessions);
  await tester.pumpAndSettle();
  await tester.tap(sessions);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a failed session list retries without collapsing the panel', (
    tester,
  ) async {
    final session = await _openProfile(tester, desktop: true);
    final l = tester.element(find.byType(ProfileScaffold)).l10n;
    session.client.failLoad = true;
    await _expandDevices(tester, l, desktop: true);
    session.client.failLoad = false;
    await tester.tap(find.text(l.retry));
    await tester.pumpAndSettle();
    expect(find.text('My phone'), findsOneWidget);
    expect(session.client.loads, 2);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  for (final desktop in [true, false]) {
    final platform = TargetPlatformVariant.only(
      desktop ? TargetPlatform.linux : TargetPlatform.android,
    );
    testWidgets(
      'verification preserves expanded sessions across a request and return',
      (tester) async {
        final session = await _openProfile(tester, desktop: desktop);
        final l = tester.element(find.byType(ProfileScaffold)).l10n;
        await _expandDevices(tester, l, desktop: desktop);
        expect(find.text('My phone'), findsOneWidget);
        final verify = find.text(l.matrixVerifyDevice('OTHER'));
        await tester.ensureVisible(verify);
        await tester.pumpAndSettle();
        await tester.tap(verify);
        await tester.pump();
        expect(
          tester
              .widget<ListTile>(
                find.widgetWithText(ListTile, l.matrixVerifyDevice('OTHER')),
              )
              .onTap,
          isNull,
        );
        session.client.other.started.complete(_Verification());
        await tester.pumpAndSettle();
        expect(find.text(l.matrixWaiting), findsOneWidget);
        final request = session.pendingVerifications.single;
        request.state = KeyVerificationState.done;
        session.pendingVerifications.clear();
        session.updatesController.add(null);
        await tester.pumpAndSettle();
        expect(find.text(l.matrixVerified), findsOneWidget);
        if (desktop) {
          DesktopWindows.close(tester.element(find.text(l.matrixVerified)));
        } else {
          await tester.pageBack();
        }
        await tester.pumpAndSettle();
        expect(find.text('My phone'), findsOneWidget);
        expect(session.client.loads, 1);
      },
      variant: platform,
    );
    testWidgets('account sections and blocked contacts', (tester) async {
      await _openProfile(tester, desktop: desktop);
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
    }, variant: platform);
  }
}
