// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/translate/local_model_engine.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/settings/local_model_panel.dart';

import '../../translate/local_model_fakes.dart';

void main() {
  for (final locale in ['zh', 'en']) {
    testWidgets('manage offline directions in $locale', (tester) async {
      final mobile = locale == 'zh';
      final store = FakeModelStore();
      final runtime = FakeModelRuntime();
      final engine = LocalModelEngine(store: store, runtime: runtime);
      addTearDown(engine.release);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(mobile ? 320 : 840, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: mobile ? AppThemeTokens.dark() : AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale(locale),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                textScaler: TextScaler.linear(mobile ? 1.6 : 1),
              ),
              child: SingleChildScrollView(
                child: LocalModelPanel(engine: engine),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(LocalModelPanel)).l10n;
      final direction = mobile ? 'English → 中文' : '中文 → English';
      expect(find.text(direction), findsOneWidget);
      expect(store.installs, 0);
      final testButton = find.widgetWithText(
        FilledButton,
        l.translationModelTest,
      );
      expect(tester.widget<FilledButton>(testButton).onPressed, isNull);
      store.gate = Completer<void>();
      await tester.tap(find.text(l.translationModelDownload));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.tap(find.byTooltip(l.cancel));
      await tester.pumpAndSettle();
      expect(store.models, isEmpty);
      store.gate = null;
      await tester.tap(find.text(l.translationModelDownload));
      await tester.pumpAndSettle();
      expect(find.text(l.translationModelInstalled), findsOneWidget);
      expect(tester.widget<FilledButton>(testButton).onPressed, isNotNull);
      final pickers = tester.widgetList<OptionField<String>>(
        find.byType(OptionField<String>),
      );
      (mobile ? pickers.first : pickers.last).onChanged!('fr');
      await tester.pumpAndSettle();
      expect(find.text(l.translationModelPivot), findsOneWidget);
      expect(find.text(l.translationModelDownload), findsOneWidget);
      expect(tester.widget<FilledButton>(testButton).onPressed, isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
