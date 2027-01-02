// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/platform/migration_file_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/migration_file_web.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/text_input_dialog.dart';
import 'package:resonchat/ui_features/settings/migration_dialog.dart';
import 'package:resonchat/ui_features/settings/migration_import.dart';

class MigrationSection extends ConsumerStatefulWidget {
  const MigrationSection({super.key});

  @override
  ConsumerState<MigrationSection> createState() => _MigrationSectionState();
}

class _MigrationSectionState extends ConsumerState<MigrationSection>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => _busy;

  bool _busy = false;
  ({String count, String userId})? _progress;

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    updateKeepAlive();
    try {
      await operation();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
        updateKeepAlive();
      }
    }
  }

  Future<void> _export() async {
    final l = context.l10n;
    final hub = ref.read(accountHubProvider);
    if (hub.accounts.isEmpty) {
      AppNotice.of(context).info(l.migrationEmpty);
      return;
    }
    final options = await migrationExportDialog(context, hub.accounts);
    if (options == null || !mounted) return;
    final total = options.accounts.length;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    var saved = 0;
    final failed = <String>[];
    // Keep only one account offline and write one file at a time.
    for (final (index, account) in options.accounts.indexed) {
      if (!mounted) return;
      // Ask only for this account, before taking it offline. Matrix sessions
      // normally persist a device rather than a password.
      final savedPassword = account.config.password;
      final password = savedPassword != null && savedPassword.isNotEmpty
          ? savedPassword
          : await showTextInputDialog(
              context,
              l.currentPassword,
              description: l.migrationAccountPasswordPrompt(account.userId),
              secret: true,
              validator: (value) =>
                  value == null || value.isEmpty ? l.passwordRequired : null,
            );
      if (!mounted) return;
      if (password == null) break;
      final progress = (count: '${index + 1}/$total', userId: account.userId);
      setState(() => _progress = progress);
      try {
        final completed = await hub.migrateOffline(account, (db) async {
          final bytes = exportMigration(
            db,
            account,
            password,
            identity: options.identity,
            attachments: options.attachments,
          );
          if (!mounted) return false;
          return saveMigrationFile(
            'resonchat-$stamp-${index + 1}.resonbackup',
            '${l.migrationExport} (${progress.count}) ${progress.userId}',
            bytes,
            () async {
              if (!mounted) return false;
              return await showAdaptiveForm<bool>(
                    size: FormSize.large,
                    context: context,
                    builder: (ctx) => AdaptiveDialog(
                      title: Text(l.migrationExport),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(progress.count),
                          Text(progress.userId),
                          const SizedBox(height: 12),
                          Text(l.migrationDownloadCheck),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: Text(l.cancel),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: Text(l.migrationDownloaded),
                        ),
                      ],
                    ),
                  ) ??
                  false;
            },
          );
        }, leaveDisabled: (ok) => ok && options.identity);
        if (!completed) break;
        saved++;
      } catch (_) {
        failed.add(account.userId);
      }
    }
    if (!mounted) return;
    if (saved == 0 && failed.isNotEmpty) {
      AppNotice.of(context)
          .error(l.migrationExportFailed(l.joinLabels(failed)));
      return;
    }
    final summary = [
      l.migrationExportDone(saved, total),
      if (saved > 0 && options.identity) l.migrationSaved,
      if (failed.isNotEmpty) l.migrationExportFailed(l.joinLabels(failed)),
    ].join('\n');
    final notices = AppNotice.of(context);
    if (failed.isNotEmpty) {
      notices.warning(summary);
    } else if (saved == total) {
      notices.success(summary);
    } else {
      notices.info(summary);
    }
  }

  Future<void> _import() async {
    final hub = ref.read(accountHubProvider);
    if (hub.sessions.isEmpty) {
      AppNotice.of(context).info(context.l10n.migrationNoMatch);
      return;
    }
    await importBackup(context, hub: hub);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.l10n;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.save_alt),
          title: Text(l.migrationExport),
          subtitle: Text(_progress?.userId ?? l.migrationExportSummary),
          trailing: _progress == null ? null : Text(_progress!.count),
          onTap: _busy ? null : () => unawaited(_run(_export)),
        ),
        ListTile(
          leading: const Icon(Icons.restore),
          title: Text(l.migrationImport),
          subtitle: Text(l.migrationImportSummary),
          onTap: _busy ? null : () => unawaited(_run(_import)),
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
