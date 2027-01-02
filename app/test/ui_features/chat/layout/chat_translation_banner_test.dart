// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/chat_translations.dart';
import 'package:resonchat/ui_features/chat/layout/chat_translation_banner.dart';

const _online = TranslationPrefs(
  engine: TranslationEngineId.libreTranslate,
  baseUrl: 'https://translate.example.org/v1/private-path',
  apiKey: 'mock-key',
  deepLPro: false,
);

void main() {
  late ChatTranslations controller;
  late List<ChatTranslationChoice> choices;

  Future<AppLocalizations> mount(
    WidgetTester tester, {
    bool desktop = false,
    TranslationPrefs prefs = _online,
  }) async {
    debugDefaultTargetPlatformOverride = desktop
        ? TargetPlatform.linux
        : TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(desktop ? 1040 : 320, 780);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: desktop);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    choices = [];
    controller = ChatTranslations(
      settings: Stream.value(prefs),
      choice: Future.value(const ChatTranslationChoice.disabled()),
      save: (choice) async => choices.add(choice),
      service: translationService,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          chatTranslationsProvider.overrideWith((_, _) => controller),
        ],
        child: MaterialApp(
          locale: Locale(desktop ? 'en' : 'zh'),
          theme: desktop ? AppThemeTokens.light() : AppThemeTokens.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                Builder(
                  builder: (context) => TextButton(
                    onPressed: () => enableChatTranslation(context, controller),
                    child: Text(context.l10n.autoTranslateChat),
                  ),
                ),
                const ChatTranslationBanner(chatKey: 'test'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l10n = tester.element(find.byType(ChatTranslationBanner)).l10n;
    expect(find.text(l10n.showOriginal), findsNothing);
    controller.observe(
      [
        ChatMessage(
          id: 'row',
          conversationId: 'test',
          sender: 'peer',
          body: desktop ? '你好' : 'Hello',
          timestamp: DateTime(2026),
          incoming: true,
          sendStatus: 0,
          security: const MessageSecurity.plaintext(),
        ),
      ],
      language: desktop ? 'en' : 'zh',
      hasTranslation: (_) => false,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.showOriginal), findsNothing);
    expect(choices, isEmpty);
    return l10n;
  }

  for (final desktop in [false, true]) {
    testWidgets(
      'manual enable, consent and show original (desktop: $desktop)',
      (tester) async {
        final l = await mount(tester, desktop: desktop);
        final bar = find.text(l.autoTranslateChat);
        expect(bar, findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(bar);
        await tester.pumpAndSettle();
        expect(find.textContaining('translate.example.org'), findsOneWidget);
        expect(find.textContaining('mock-key'), findsNothing);
        expect(find.textContaining('private-path'), findsNothing);
        await tester.tap(find.text(l.cancel));
        await tester.pumpAndSettle();
        expect(choices, isEmpty);
        await tester.tap(bar);
        await tester.pumpAndSettle();
        await tester.tap(find.text(l.enableAutoTranslation));
        await tester.pumpAndSettle();
        expect(choices.single.enabledRevision, _online.revision);
        await tester.tap(find.text(l.showOriginal));
        await tester.pumpAndSettle();
        expect(controller.enabled, isFalse);
        expect(bar, findsOneWidget);
        expect(choices.last.enabledRevision, isNull);
        expect(find.text(l.showOriginal), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('setup is not automatic translation consent', (tester) async {
    final db = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(db);
    addTearDown(db.close);
    final l = await mount(tester, prefs: TranslationPrefs.defaults);
    await tester.tap(find.text(l.autoTranslateChat));
    await tester.pumpAndSettle();
    expect(find.text(l.translationEngine), findsOneWidget);
    Navigator.pop(tester.element(find.text(l.translationEngine)));
    await tester.pumpAndSettle();
    expect(choices, isEmpty);
    expect(controller.enabled, isFalse);
  });
}
