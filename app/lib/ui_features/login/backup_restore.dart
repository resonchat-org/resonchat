// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/migration/backup_restore.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/settings/migration_import.dart';

/// Owns the picker until sign-in takes over a pending restore.
mixin BackupRestoreAction<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  bool _importing = false;
  bool _working = false;
  bool get importingBackup => _importing;

  /// True only while the file is actually being read, staged or restored.
  bool get backupImportWorking => _working;

  void _setBackupImportWorking(bool working) {
    if (!mounted || _working == working) return;
    setState(() => _working = working);
  }

  Widget restoreBackupButton({
    required void Function(PendingBackupRestore) onPending,
    required VoidCallback onImported,
    bool enabled = true,
  }) => TextButton.icon(
    key: const ValueKey('restore-from-backup'),
    icon: const Icon(Icons.restore),
    label: Text(context.l10n.restoreFromBackup),
    onPressed: !enabled || _importing
        ? null
        : () async {
            if (_importing) return;
            setState(() => _importing = true);
            try {
              final result = await importBackup(
                context,
                hub: ref.read(accountHubProvider),
                allowPendingLogin: true,
                onBusyChanged: _setBackupImportWorking,
              );
              if (!mounted) {
                await result.pending?.close();
              } else if (result.pending case final pending?) {
                onPending(pending);
              } else if (result.count != null) {
                onImported();
              }
            } finally {
              if (mounted) {
                setState(() {
                  _importing = false;
                  _working = false;
                });
              }
            }
          },
  );
}
