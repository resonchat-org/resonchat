// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';

/// Two grids: who has read this message, and who has not.
Future<void> showGroupReadSheet(
  BuildContext context, {
  required Widget read,
  required Widget unread,
}) {
  return showAdaptivePanel<void>(
    context: context,
    size: FormSize.large,
    title: context.l10n.readReceipts,
    scrollable: false,
    builder: (context) {
      final l10n = context.l10n;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _heading(context.appText.sectionHeader, l10n.deliveryRead),
              read,
              _heading(context.appText.sectionHeader, l10n.unread),
              unread,
            ],
          ),
        ),
      );
    },
  );
}

Widget _heading(TextStyle style, String label) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(8, 12, 16, 4),
    child: Text(label, style: style),
  );
}
