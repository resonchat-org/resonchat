// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/persistence/account/storage_usage.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/settings/storage_page.dart';

class _Hub extends Fake implements AccountHub {
  AccountStorage? selection;

  @override
  Future<Map<Account, AccountStorage>> storageUsage() async => {
    const StoredAccount(
      id: 'a',
      config: XmppConfig('a@test', '', null),
    ): AccountStorage(
      {CacheGroup.avatars: 768, CacheGroup.thumbnails: 256},
      {
        'photo': (
          kind: FileKind.images,
          bytes: 64,
          references: {(chat: 'chat', event: '1')},
        ),
        'pdf': (
          kind: FileKind.documents,
          bytes: 32,
          references: {(chat: 'chat', event: '2')},
        ),
      },
    ),
  };

  @override
  Future<bool> clearSelectedStorage(Map<Account, AccountStorage> data) async {
    selection = data.values.single;
    return true;
  }
}

void main() {
  for (final small in [true, false]) {
    testWidgets('select one category and confirm, narrow = $small', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(
        small ? const Size(320, 640) : const Size(960, 900),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final hub = _Hub();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountHubProvider.overrideWithValue(hub),
            searchableChatsProvider.overrideWithValue({}),
          ],
          child: MaterialApp(
            theme: small ? AppThemeTokens.dark() : AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(small ? 2 : 1)),
              child: child!,
            ),
            home: const StoragePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        final target = find.text(text);
        if (target.evaluate().isEmpty) {
          await tester.scrollUntilVisible(target, 250);
        }
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Cache · 1.0 KB');
      await tap('Thumbnails');
      await tap('Clear 256 B');
      await tap('Clear');
      expect(hub.selection!.cache, {CacheGroup.thumbnails: 256});
      expect(hub.selection!.files, isEmpty);
      hub.selection = null;
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
      await tester.pumpAndSettle();
      if (!small) {
        await tap('All chats');
        await tap('chat');
        expect(find.textContaining('Cache ·'), findsNothing);
        expect(find.text('96 B'), findsOneWidget);
      }
      await tap('Images');
      await tap('Clear 64 B');
      expect(hub.selection, isNull);
      await tap('Clear');
      expect(hub.selection!.files.keys, ['photo']);
      expect(hub.selection!.cacheBytes, 0);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
