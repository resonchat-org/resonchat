// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';

Future<String?> showTextInputDialog(
  BuildContext context,
  String label, {
  String? hint,
  String? suffixText,
  String? initialValue,
  String? description,
  String? submit,
  bool secret = false,
  int maxLines = 1,
  TextInputType? keyboardType,
  FormFieldValidator<String>? validator,
}) {
  final field = GlobalKey<FormFieldState<String>>();
  void save(BuildContext ctx) {
    final state = field.currentState!;
    if (!state.validate()) return;
    final value = state.value ?? '';
    Navigator.pop(ctx, secret ? value : value.trim());
  }

  return showAdaptiveForm<String>(
    context: context,
    builder: (ctx) => AdaptiveDialog(
      title: Text(label),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (description != null) Text(description),
          TextFormField(
            key: field,
            initialValue: initialValue,
            keyboardType: keyboardType,
            maxLines: maxLines,
            validator: validator,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: InputDecoration(
              hintText: hint,
              suffixText: suffixText,
              errorMaxLines: 3,
            ),
            autofocus: true,
            obscureText: secret,
            autocorrect: false,
            enableSuggestions: false,
            onFieldSubmitted: maxLines == 1 ? (_) => save(ctx) : null,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(ctx.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => save(ctx),
          child: Text(submit ?? ctx.l10n.continueAction),
        ),
      ],
    ),
  );
}
