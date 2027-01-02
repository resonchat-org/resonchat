// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';

typedef MigrationOptions = ({
  List<StoredAccount> accounts,
  bool identity,
  bool attachments,
});

Future<MigrationOptions?> migrationExportDialog(
  BuildContext context,
  List<StoredAccount> accounts,
) {
  final selected = {for (final account in accounts) account.id};
  var identity = false, attachments = false;
  final l = context.l10n;
  return showAdaptiveForm<MigrationOptions>(
    size: FormSize.large,
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        return AdaptiveDialog(
          title: Text(l.migrationExport),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: selected.isNotEmpty
                  ? () => Navigator.pop(ctx, (
                      accounts: [
                        for (final a in accounts)
                          if (selected.contains(a.id)) a,
                      ],
                      identity: identity,
                      attachments: attachments,
                    ))
                  : null,
              child: Text(l.migrationExport),
            ),
          ],
        );
      },
    ),
  );
}
