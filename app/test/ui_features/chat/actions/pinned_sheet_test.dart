// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_features/chat/actions/pinned_sheet.dart';

void main() {
  testWidgets(
    'pins follow live changes and return an ID without pushing a chat',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 800);
      addTearDown(tester.view.reset);
      final pins = StreamController<List<String>>();
      addTearDown(pins.close);
      String? selected;
      String? unpinned;
      final message = ChatMessage(
        id: '1',
        eventId: 'm1',
        conversationId: 'chat',
        sender: 'Alice',
        body: 'hello',
        timestamp: DateTime(2026),
        security: const MessageSecurity.plaintext(),
        incoming: true,
        sendStatus: 0,
      );
      final withdrawn = ChatMessage(
        id: '2',
        eventId: 'removed',
        conversationId: 'chat',
        sender: 'Alice',
        body: 'Old caption',
        mediaName: 'old.pdf',
        timestamp: DateTime(2026),
        security: const MessageSecurity.plaintext(),
        incoming: true,
        sendStatus: 0,
        retracted: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pinnedIdsProvider.overrideWith((ref, key) => pins.stream),
            messagesProvider.overrideWith(
              (ref, key) => Stream.value([message, withdrawn]),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    selected = await showAdaptiveForm<String>(
                      context: context,
                      size: FormSize.large,
                      builder: (_) => PinnedSheet(
                        chatJid: 'chat',
                        onUnpin: (id) async {
                          unpinned = id;
                          pins.add([]);
                        },
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      pins.add(['m1']);
      await tester.pumpAndSettle();
      expect(find.text('hello'), findsOneWidget);
      final desktop =
          Theme.of(tester.element(find.byType(PinnedSheet))).platform ==
          TargetPlatform.linux;
      expect(
        tester.widget<Dismissible>(find.byType(Dismissible)).direction,
        desktop ? DismissDirection.none : DismissDirection.endToStart,
      );
      if (desktop) {
        await tester.drag(find.text('hello'), const Offset(-450, 0));
        await tester.pumpAndSettle();
        expect(find.text('hello'), findsOneWidget);
      }
      await tester.tap(find.byTooltip('取消置顶'));
      await tester.pumpAndSettle();
      expect(unpinned, 'm1');
      expect(find.text('暂无置顶消息'), findsOneWidget);
      expect(find.text('hello'), findsNothing);
      pins.add(['removed', 'unloaded']);
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(PinnedSheet)).l10n;
      expect(find.text(l.pinnedMessageUnavailable), findsNWidgets(2));
      expect(find.text('Old caption'), findsNothing);
      expect(find.text('old.pdf'), findsNothing);
      for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
        expect(tile.onTap, isNull);
      }
      await tester.tap(find.byTooltip(l.unpin).first);
      await tester.pumpAndSettle();
      expect(unpinned, 'removed');
      pins.add(['m1']);
      await tester.pumpAndSettle();
      await tester.tap(find.text('hello'));
      await tester.pumpAndSettle();
      expect(selected, 'm1');
      expect(find.text('open'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
  );
}
