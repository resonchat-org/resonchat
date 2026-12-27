// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/room/invitee_picker.dart';

Future<void> showInviteMemberSheet(
  BuildContext context, {
  required String accountId,
  required bool matrix,
  required Set<String> excluded,
  required Future<bool> Function(String) invite,
}) async {
  final l = context.l10n;
  List<String>? selected;
  var busy = false;
  final ok = await showAdaptiveForm<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final targets = selected;
        return AdaptiveDialog(
          title: Text(l.inviteMember),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InviteePicker(
                accountId: accountId,
                matrix: matrix,
                excluded: excluded,
                enabled: !busy,
                onChanged: (value) => update(() => selected = value),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: busy || targets == null || targets.isEmpty
                    ? null
                    : () async {
                        update(() => busy = true);
                        var success = true;
                        for (final id in targets) {
                          try {
                            if (!await invite(id)) success = false;
                          } catch (_) {
                            success = false;
                          }
                        }
                        if (ctx.mounted) Navigator.pop(ctx, success);
                      },
                child: Text(l.inviteMember),
              ),
            ],
          ),
        );
      },
    ),
  );
  if (!context.mounted || ok == null) return;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(ok ? l.inviteSent : l.inviteFailed)));
}
