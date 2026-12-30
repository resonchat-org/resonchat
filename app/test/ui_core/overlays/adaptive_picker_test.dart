// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';

void main() {
  for (final field in [true, false]) {
    testWidgets(
      'discard choices removed while a menu is open, field=$field',
      (tester) async {
        var options = ['A', 'B'];
        final results = <String>[];
        late StateSetter update;
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: StatefulBuilder(
                builder: (_, setState) {
                  update = setState;
                  return field
                      ? OptionField<String>(
                          title: 'Account',
                          value: 'A',
                          options: options,
                          label: (id) => id,
                          onChanged: results.add,
                        )
                      : OptionButton<String>(
                          title: 'Account',
                          options: options,
                          label: (id) => id,
                          onSelected: results.add,
                          child: const Text('Account'),
                        );
                },
              ),
            ),
          ),
        );
        for (final entry in ['B', 'C']) {
          await tester.tap(find.text('Account'));
          await tester.pumpAndSettle();
          update(() => options = ['A', 'C']);
          await tester.pumpAndSettle();
          await tester.tap(find.text(entry));
          await tester.pumpAndSettle();
        }
        expect(results, ['C']);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.linux,
      }),
    );
  }
}
