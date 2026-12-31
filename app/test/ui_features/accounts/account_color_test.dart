// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/accounts/account_filter_overlay.dart';
import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';

// The first two addresses produced the same hue in the old address hash.
const _xmpp = StoredAccount(
  id: 'x',
  config: XmppConfig('alice@example.org', '', null),
);
const _matrix = StoredAccount(
  id: 'm',
  config: MatrixConfig('@user120:example.org'),
);
const _other = StoredAccount(
  id: 'y',
  config: XmppConfig('bob@example.org', '', null),
);

class _Session extends Fake implements AccountSession {}

class _Hub extends Fake implements AccountHub {
  @override
  List<StoredAccount> accounts = [_xmpp, _matrix, _other];

  @override
  int get sessionRevision => 0;
  @override
  AccountSession session(String id) => _Session();
}

void main() {
  test('positions span protocols and include disabled accounts', () {
    final hub = _Hub();
    final container = ProviderContainer(
      overrides: [accountHubProvider.overrideWithValue(hub)],
    );
    addTearDown(container.dispose);
    final colors = container.read(accountMarkersProvider);
    expect(colors.values.map((m) => m.color).toSet(), hasLength(3));
    hub.accounts = [_xmpp, _matrix.copyWith(enabled: false), _other];
    expect(container.refresh(accountMarkersProvider), colors);
    hub.accounts = [_matrix, _xmpp, _other];
    final reordered = container.refresh(accountMarkersProvider);
    expect(reordered['m']!.color, colors['x']!.color);
    expect(reordered['x']!.color, colors['m']!.color);
    expect(reordered['y']!.color, colors['y']!.color);
  });

  testWidgets('only mixed lists and chat headers expose the owner on hover', (
    tester,
  ) async {
    final hub = _Hub();
    const avatar = SizedBox.square(dimension: 40);
    Widget host(bool show) => ProviderScope(
      overrides: [accountHubProvider.overrideWithValue(hub)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: AccountRing(
              accountId: _matrix.id,
              show: show,
              child: avatar,
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(host(false));
    expect(find.byType(Tooltip), findsNothing);
    await tester.pumpWidget(host(true));
    expect(tester.getSize(find.byWidget(avatar)), const Size.square(40));
    expect(find.textContaining(_matrix.userId), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.byWidget(avatar)));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text(_matrix.userId), findsOneWidget);
    expect(find.text(_matrix.label), findsOneWidget);
    expect(find.byType(AccountDot), findsOneWidget);
    expect(
      tester.getCenter(find.text(_matrix.userId)).dy,
      closeTo(tester.getCenter(find.text(_matrix.label)).dy, 1),
    );
    expect(find.textContaining(' · '), findsNothing);
    await mouse.removePointer();
    await tester.pumpAndSettle();
  });

  testWidgets('a removed account requires an explicit replacement', (
    tester,
  ) async {
    final hub = _Hub()..accounts = [_xmpp.copyWith(displayName: _xmpp.userId)];
    String? selected;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [accountHubProvider.overrideWithValue(hub)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: AccountActionPicker(
              selectedId: _other.id,
              onChanged: (id) => selected = id,
            ),
          ),
        ),
      ),
    );
    final field = find.byType(OptionField<String>);
    expect(tester.widget<OptionField<String>>(field).value, isNull);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.text(_xmpp.userId), findsOneWidget);
    await tester.tap(find.text(_xmpp.userId));
    await tester.pumpAndSettle();
    expect(selected, _xmpp.id);
  });

  for (final width in [390.0, 1100.0]) {
    testWidgets(
      'account filter retains dots and full addresses at $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final hub = _Hub()
          ..accounts = [_xmpp, _matrix, _other.copyWith(enabled: false)];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [accountHubProvider.overrideWithValue(hub)],
            child: MaterialApp(
              theme: width > 800
                  ? AppThemeTokens.dark()
                  : AppThemeTokens.light(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: AccountFilterOverlay(
                  accounts: hub.accounts,
                  selectedAccountId: _matrix.id,
                  onSelected: (_) {},
                  builder: (button) => button,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<AccountDot>(find.byType(AccountDot)).accountId,
          _matrix.id,
        );
        await tester.tap(find.byIcon(Icons.menu));
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(
            StatusLabel,
            tester
                .element(find.byType(AccountFilterOverlay))
                .l10n
                .accountDisabled,
          ),
          findsOneWidget,
        );
        for (final account in hub.accounts) {
          expect(find.textContaining(account.userId), findsWidgets);
          expect(
            find.byWidgetPredicate(
              (w) => w is AccountDot && w.accountId == account.id,
            ),
            findsWidgets,
          );
        }
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        width > 800 ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }

  for (final width in [390.0, 1100.0]) {
    for (final dark in [false, true]) {
      testWidgets(
        'filtered picker uses global account order at $width, dark=$dark',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final hub = _Hub();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [accountHubProvider.overrideWithValue(hub)],
              child: MaterialApp(
                theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 800),
                    textScaler: TextScaler.linear(1.3),
                    disableAnimations: true,
                  ),
                  child: Scaffold(
                    body: AccountActionPicker(
                      protocol: ProtocolId.xmpp,
                      selectedId: _other.id,
                      onChanged: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final colors = ProviderScope.containerOf(
            tester.element(find.byType(AccountActionPicker)),
          ).read(accountMarkersProvider);
          final field = tester.widget<OptionField<String>>(
            find.byType(OptionField<String>),
          );
          expect(field.label(_other.id), contains(_other.userId));
          void checkIdentity(StoredAccount account) {
            expect(find.textContaining(' · '), findsNothing);
            expect(
              tester.getCenter(find.text(account.label)).dy,
              closeTo(tester.getCenter(find.text(account.userId)).dy, 1),
            );
          }

          checkIdentity(_other);
          final dot = tester.widget<Container>(
            find.descendant(
              of: find.byType(AccountDot),
              matching: find.byType(Container),
            ),
          );
          expect(
            (dot.decoration! as BoxDecoration).color,
            colors[_other.id]!.color,
          );
          await tester.tap(find.byType(AccountActionPicker));
          await tester.pumpAndSettle();
          checkIdentity(_xmpp);
          expect(find.text(_matrix.userId), findsNothing);
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(
          width > 800 ? TargetPlatform.linux : TargetPlatform.android,
        ),
      );
    }
  }
}
