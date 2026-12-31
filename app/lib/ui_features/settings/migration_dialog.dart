// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';

typedef MigrationOptions = ({
  List<StoredAccount> accounts,
  String password,
  bool identity,
  bool attachments,
});

Future<MigrationOptions?> migrationDialog(
  BuildContext context,
  List<StoredAccount> accounts, {
  bool exporting = false,
}) {
  final selected = {for (final account in accounts) account.id};
  var password = '', confirmation = '';
  var identity = false, attachments = false;
  final l = context.l10n;
  return showAdaptiveForm<MigrationOptions>(
    size: FormSize.large,
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final valid = exporting
            ? selected.isNotEmpty &&
                  password.trim().length >= 12 &&
                  password == confirmation
            : password.isNotEmpty;
        return AdaptiveDialog(
          title: Text(exporting ? l.migrationExport : l.migrationImport),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (exporting) ...[
                Text(l.migrationScope),
                for (final account in accounts)
                  CheckboxListTile(
                    key: ValueKey(account.id),
                    contentPadding: EdgeInsets.zero,
                    title: Text(account.userId),
                    subtitle: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(account.protocol.name),
                        if (!account.enabled) StatusLabel(l.accountDisabled),
                      ],
                    ),
                    value: selected.contains(account.id),
                    onChanged: (checked) => update(() {
                      if (checked == true) {
                        selected.add(account.id);
                      } else {
                        selected.remove(account.id);
                      }
                    }),
                  ),
              ],
              TextField(
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: exporting
                      ? l.migrationNewPassword
                      : l.migrationPassword,
                ),
                onChanged: (v) => update(() => password = v),
              ),
              if (exporting) ...[
                TextField(
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: l.confirmPassword,
                    errorText:
                        confirmation.isNotEmpty && password != confirmation
                        ? l.passwordMismatch
                        : null,
                  ),
                  onChanged: (v) => update(() => confirmation = v),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.migrationIdentity),
                  subtitle: Text(l.migrationIdentityNote),
                  value: identity,
                  onChanged: (v) => update(() => identity = v == true),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.migrationAttachments),
                  subtitle: Text(l.migrationAttachmentsSummary),
                  value: attachments,
                  onChanged: (v) => update(() => attachments = v == true),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: valid
                  ? () => Navigator.pop(ctx, (
                      accounts: [
                        for (final a in accounts)
                          if (selected.contains(a.id)) a,
                      ],
                      password: password,
                      identity: identity,
                      attachments: attachments,
                    ))
                  : null,
              child: Text(exporting ? l.migrationExport : l.migrationImport),
            ),
          ],
        );
      },
    ),
  );
}
