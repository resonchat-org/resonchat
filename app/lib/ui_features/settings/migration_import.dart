// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared backup import used by Settings, welcome and sign-in. The file is
// staged so a first-run restore can wait until the matching account signs in.

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/migration/backup_restore.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/platform/migration_file_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/migration_file_web.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/text_input_dialog.dart';

/// Result of [importBackup]. [pending] is set when sign-in must finish first.
class BackupImportResult {
  const BackupImportResult.cancelled() : count = null, pending = null;
  const BackupImportResult.imported(this.count) : pending = null;
  const BackupImportResult.pending(this.pending) : count = null;

  final int? count;
  final PendingBackupRestore? pending;
}

Future<StoredAccount?> _chooseImportAccount(
  BuildContext context, {
  required List<StoredAccount> accounts,
  required PendingBackupRestore? backup,
}) {
  final l = context.l10n;
  return showAdaptiveForm<StoredAccount>(
    size: FormSize.large,
    context: context,
    builder: (ctx) => AdaptiveDialog(
      title: Text(l.migrationImportTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            backup == null
                ? l.migrationKeys
                : backup.replacesIdentity
                ? l.migrationReplace
                : l.migrationMerge,
          ),
          for (final account in accounts)
            ListTile(
              title: Text(account.userId),
              subtitle: Text(account.protocol.name),
              onTap: () => Navigator.pop(ctx, account),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
      ],
    ),
  );
}

/// Picks a backup and imports it into a matching signed-in account.
///
/// When [allowPendingLogin] is true, only files that include an account
/// identity are accepted. If no matching session exists, the file is staged
/// so welcome or sign-in can finish after that account connects.
Future<BackupImportResult> importBackup(
  BuildContext context, {
  required AccountHub hub,
  bool allowPendingLogin = false,
  ValueChanged<bool>? onBusyChanged,
}) async {
  final l = context.l10n;
  Future<T> working<T>(Future<T> Function() action) async {
    onBusyChanged?.call(true);
    try {
      return await action();
    } finally {
      onBusyChanged?.call(false);
    }
  }

  ByteReader? input;
  PendingBackupRestore? backup;
  StagedRows? keys;
  try {
    final picked = await FilePicker.pickFile(
      webOptions: migrationPickerOptions,
    );
    if (picked == null || !context.mounted) {
      return const BackupImportResult.cancelled();
    }
    final reader = input = ByteReader(picked.readAsByteStream());
    final (:format, :bytes) = await working(() => readMigrationSource(reader));
    if (!context.mounted) return const BackupImportResult.cancelled();
    if (allowPendingLogin && !format.hasAccountIdentity) {
      AppNotice.of(context).info(l.restoreBackupNoAccount);
      return const BackupImportResult.cancelled();
    }
    var password = '';
    if (format.requiresPassword) {
      final entered = await showTextInputDialog(
        context,
        l.migrationImport,
        hint: l.migrationPassword,
        description: format == MigrationFormat.native
            ? l.migrationNativePasswordHint
            : null,
        submit: l.migrationImport,
        secret: true,
        validator: (value) =>
            value == null || value.isEmpty ? l.passwordRequired : null,
      );
      if (entered == null || !context.mounted) {
        return const BackupImportResult.cancelled();
      }
      password = entered;
    }
    if (format.hasAccountIdentity) {
      backup = await working(
        () => stageBackupRestore(bytes, password, format: format),
      );
    } else {
      keys = await working(() => StagedRows.megolm(bytes, password));
    }
    if (!context.mounted) return const BackupImportResult.cancelled();
    final destination = backup;
    final accounts = hub.accounts
        .where(
          (account) =>
              account.enabled &&
              (destination == null
                  ? account.protocol == ProtocolId.matrix
                  : account.identity ==
                        (destination.protocol, destination.userId)) &&
              hub.session(account.id) != null,
        )
        .toList();
    if (accounts.isEmpty) {
      if (allowPendingLogin && destination != null) {
        backup = null; // The login page owns the open backup from here.
        return BackupImportResult.pending(destination);
      }
      AppNotice.of(context).info(l.migrationNoMatch);
      return const BackupImportResult.cancelled();
    }
    final target = await _chooseImportAccount(
      context,
      accounts: accounts,
      backup: destination,
    );
    if (target == null || !context.mounted) {
      return const BackupImportResult.cancelled();
    }
    final count = destination == null
        ? await working(
            () => importMegolm(
              (hub.session(target.id) as MatrixSession).client,
              keys!.read,
            ),
          )
        : await working(() => destination.restore(hub, target));
    if (context.mounted) {
      AppNotice.of(context).success(l.migrationImportDone(count));
    }
    return BackupImportResult.imported(count);
  } catch (_) {
    if (context.mounted) {
      AppNotice.of(context).error(l.migrationImportFailed(l.migrationError));
    }
    return const BackupImportResult.cancelled();
  } finally {
    await keys?.close();
    await backup?.close();
    await input?.cancel();
  }
}
