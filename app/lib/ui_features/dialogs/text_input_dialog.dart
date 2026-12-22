// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';

Future<String?> showTextInputDialog(
  BuildContext context,
  String label, {
  String? hint,
  String? initialValue,
  String? description,
  String? submit,
  bool secret = false,
}) async {
  String value = initialValue ?? '';
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(label),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (description != null) Text(description),
          TextFormField(
            initialValue: value,
            decoration: InputDecoration(hintText: hint),
            autofocus: true,
            obscureText: secret,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (v) => value = v,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(ctx.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, secret ? value : value.trim()),
          child: Text(submit ?? ctx.l10n.continueAction),
        ),
      ],
    ),
  );
}
