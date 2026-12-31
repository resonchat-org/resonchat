// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/roster/vcard.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/list_cell.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/contacts/contacts_tiles.dart';
import 'package:resonchat/ui_features/contacts/desktop_contacts.dart';
import 'package:resonchat/ui_features/contacts/manual_join_indicator.dart';
import 'package:resonchat/ui_features/contacts/xmpp/contact_profile_page.dart';

void main() {
  const account = StoredAccount(
    id: 'one',
    displayName: 'Work',
    config: XmppConfig('alice@example.org', '', null),
  );
  for (final lang in ['zh', 'en']) {
    testWidgets('manual join tooltip fits narrow rows in $lang', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale(lang),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(2)),
              child: SizedBox(
                width: 260,
                child: ListCell(
                  leading: const SizedBox.square(dimension: 44),
                  title: 'Group with a long title',
                  subtitle: const Text(
                    'a-very-long-address@conference.example.org',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () {},
                  trailing: const ManualJoinIndicator(),
                ),
              ),
            ),
          ),
        ),
      );
      final tag = find.byIcon(Icons.no_meeting_room_outlined);
      final label = tester.element(tag).l10n.bookmarkAutoJoinOff;
      expect(tester.widget<Icon>(tag).size, 16);
      expect(find.byTooltip(label), findsOneWidget);
      expect(find.text(label), findsNothing);
      await tester.longPress(tag);
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(tester.getRect(tag).right, lessThanOrEqualTo(260));
      expect(tester.takeException(), isNull);
    });
  }
  for (final dark in [false, true]) {
    testWidgets(
      'account, counts and work details have separate labels, dark=$dark',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accountMarkersProvider.overrideWithValue({
                for (final id in ['one', 'two'])
                  id: (label: id, userId: id, color: Colors.blue),
              }),
            ],
            child: MaterialApp(
              theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
                  child: const SizedBox(
                    width: 300,
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          ContactOwnerAccount(account: account),
                          SearchSectionHeader(title: 'Groups', count: 12),
                          ContactVCardDetails(
                            card: VCard(
                              organisation: 'Company',
                              jobTitle: 'Engineer',
                              role: 'Mentor',
                            ),
                          ),
                          ContactVCardDetails(
                            card: VCard(jobTitle: 'Designer'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.text('Work'), findsOneWidget);
        expect(find.text(account.userId), findsOneWidget);
        expect(find.byType(AccountDot), findsOneWidget);
        expect(find.text('Company'), findsOneWidget);
        expect(find.text('Engineer\nMentor'), findsOneWidget);
        expect(find.text('Designer'), findsOneWidget);
        expect(
          tester.getCenter(find.text('12')).dx,
          greaterThan(tester.getCenter(find.text('Groups')).dx),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
