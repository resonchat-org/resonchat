// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

Future<bool> showConfirmationDialog(
  BuildContext context, {
  required String title,
  String? body,
  String? actionLabel,
  bool destructive = false,
}) async {
  final l10n = context.l10n;
  final label = actionLabel ?? l10n.confirmAction;
  final confirmed = await showAdaptiveForm<bool>(
    size: FormSize.confirmation,
    context: context,
    builder: (ctx) => AdaptiveDialog(
      title: Text(title),
      content: body == null ? null : Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(l10n.cancel),
        ),
        if (destructive)
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(label, style: TextStyle(color: ctx.appColors.danger)),
          )
        else
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(label),
          ),
      ],
    ),
  );
  return confirmed == true;
}
