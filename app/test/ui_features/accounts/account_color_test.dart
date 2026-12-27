// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';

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

class _Hub extends Fake implements AccountHub {
  @override
  List<StoredAccount> accounts = [_xmpp, _matrix, _other];
}

void main() {
  test('positions span protocols and include disabled accounts', () {
    final hub = _Hub();
    final container = ProviderContainer(
      overrides: [accountHubProvider.overrideWithValue(hub)],
    );
    addTearDown(container.dispose);
    final colors = container.read(accountPickerColorsProvider);
    expect(colors.values.toSet(), hasLength(3));
    hub.accounts = [_xmpp, _matrix.copyWith(enabled: false), _other];
    expect(container.refresh(accountPickerColorsProvider), colors);
    hub.accounts = [_matrix, _xmpp, _other];
    final reordered = container.refresh(accountPickerColorsProvider);
    expect(reordered['m'], colors['x']);
    expect(reordered['x'], colors['m']);
    expect(reordered['y'], colors['y']);
  });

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
                      accounts: const [_other, _xmpp],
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
          ).read(accountPickerColorsProvider);
          final field = tester.widget<OptionField<String>>(
            find.byType(OptionField<String>),
          );
          final dot = field.leading!(_other.id) as Container;
          expect((dot.decoration! as BoxDecoration).color, colors[_other.id]);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
