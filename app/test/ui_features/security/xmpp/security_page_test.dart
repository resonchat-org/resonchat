// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/security/xmpp/security_page.dart';
import 'package:resonchat/ui_features/security/xmpp/security_viewmodel.dart';

class _Security extends SecurityViewModel {
  _Security(super.chatKey);

  @override
  SecurityUiState build() => const SecurityUiState(peerLoading: false);
}

void main() {
  for (final desktop in [true, false]) {
    testWidgets(
      'encryption details use one surface in a task, desktop=$desktop',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 1200 : 360, 800);
        addTearDown(tester.view.reset);
        final key = const ChatRef(
          accountId: 'account',
          conversationId: 'bob@example.org',
        ).key;
        final page = SecurityPage(chatJid: key);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              securityViewModelProvider(key).overrideWith(() => _Security(key)),
              chatTrackProvider.overrideWith((_, _) async => Track.standard),
            ],
            child: MaterialApp(
              theme: desktop ? AppThemeTokens.light() : AppThemeTokens.dark(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: desktop
                  ? const DesktopWindows(child: SizedBox.expand())
                  : page,
            ),
          ),
        );
        if (desktop) {
          tester
              .state<DesktopWindowsState>(find.byType(DesktopWindows))
              .showTask(DesktopTask.security, (_) => page);
        }
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(SecurityPage));
        final l = context.l10n;
        expect(find.text(l.trustKeysErrorTitle), findsOneWidget);
        final inner = find.descendant(
          of: find.byType(ExpressiveCard),
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.borderRadius != null,
          ),
        );
        expect(inner, desktop ? findsNothing : findsOneWidget);
        if (desktop) {
          final surface = find
              .ancestor(
                of: find.text(l.trustKeysErrorTitle),
                matching: find.byType(Material),
              )
              .first;
          expect(
            tester.widget<Material>(surface).color,
            Theme.of(context).colorScheme.surfaceBright,
          );
          await tester.tap(find.text(l.cancel));
          await tester.pumpAndSettle();
          expect(find.byType(SecurityPage), findsNothing);
        }
      },
    );
  }
}
