// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';

Future<T?> showMemberSheet<T>(
  BuildContext context, {
  required String name,
  String? address,
  required List<Widget> Function(BuildContext) actions,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  builder: (sheetContext) => SafeArea(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(name),
            subtitle: address == null
                ? null
                : Text(
                    address,
                    style: TextStyle(color: context.appColors.textSecondary),
                  ),
          ),
          ...actions(sheetContext),
          const SizedBox(height: 8),
        ],
      ),
    ),
  ),
);

// Wait for the member sheet to close before opening a second route.
Future<bool> confirmMemberAction(
  BuildContext context, {
  required String title,
  required String body,
  required String actionLabel,
}) async {
  await WidgetsBinding.instance.endOfFrame;
  if (!context.mounted) return false;
  return showConfirmationDialog(
    context,
    title: title,
    body: body,
    actionLabel: actionLabel,
    destructive: true,
  );
}
