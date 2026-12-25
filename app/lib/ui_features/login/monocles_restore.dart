// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Fresh-install restore path for monocles `.ceb` backups. The backup contains
// chat history and attachments, but not the account password, so the file is
// staged and validated before handing off to login.

import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/migration_file_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/migration_file_web.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';

/// A validated monocles backup waiting for the matching account to sign in.
class PendingMonoclesRestore {
  PendingMonoclesRestore._(this.jid, this._password, this._read, this._delete);

  final String jid;
  final String _password;
  final Stream<Uint8List> Function() _read;
  final Future<void> Function() _delete;
  bool _closed = false;

  /// Restores the staged backup into [account] and returns imported records.
  Future<int> restore(
    AccountHub hub,
    StoredAccount account, {
    MediaStore? media,
  }) async {
    if (_closed) throw StateError('Restore already closed');
    if (account.protocol != ProtocolId.xmpp || account.userId != jid) {
      throw const FormatException();
    }
    return hub.migrateOffline(account, (db) async {
      final input = await MigrationInput.open(
        _read(),
        _password,
        format: MigrationFormat.ceb,
      );
      try {
        return await input.restore(db, account, media: media);
      } finally {
        await input.close();
      }
    });
  }

  /// Removes the staged encrypted file.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _delete();
  }
}

/// Copies the encrypted source to temporary storage and checks its password
/// and account header without reading the message rows yet.
Future<PendingMonoclesRestore> stageMonoclesBackup(
  Stream<Uint8List> source,
  String password,
) async {
  if (password.isEmpty) throw const FormatException();
  final staged = await stageMigration(source);
  try {
    final input = await MigrationInput.open(
      staged.read(),
      password,
      format: MigrationFormat.ceb,
    );
    try {
      final raw = input.header['user'];
      if (raw is! String) throw const FormatException();
      final jid = XmppConfig.normalize(raw);
      final at = jid.indexOf('@');
      if (at <= 0 || at == jid.length - 1 || jid.contains(' ')) {
        throw const FormatException();
      }
      return PendingMonoclesRestore._(
        jid,
        password,
        staged.read,
        staged.delete,
      );
    } finally {
      await input.close();
    }
  } catch (_) {
    await staged.delete();
    rethrow;
  }
}

/// Lets the user choose and unlock a monocles `.ceb` backup.
Future<PendingMonoclesRestore?> pickMonoclesBackup(BuildContext context) async {
  final l10n = context.l10n;
  void message(String text) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  final picked = await FilePicker.pickFile(webOptions: migrationPickerOptions);
  if (picked == null || !context.mounted) return null;
  final reader = ByteReader(picked.readAsByteStream());
  try {
    final prefix = await reader.read(10);
    final MigrationFormat format;
    try {
      format = detect(prefix);
    } catch (_) {
      message(l10n.restoreBackupWrongFormat);
      return null;
    }
    if (format != MigrationFormat.ceb) {
      message(l10n.restoreBackupWrongFormat);
      return null;
    }
    if (!context.mounted) return null;
    final password = await _restorePasswordDialog(context);
    if (password == null || !context.mounted) return null;
    Stream<Uint8List> source() async* {
      yield prefix;
      yield* reader.remaining();
    }

    try {
      return await stageMonoclesBackup(source(), password);
    } catch (_) {
      message(l10n.migrationImportFailed(l10n.migrationError));
      return null;
    }
  } catch (_) {
    message(l10n.migrationImportFailed(l10n.migrationError));
    return null;
  } finally {
    await reader.cancel();
  }
}

Future<String?> _restorePasswordDialog(BuildContext context) {
  var password = '';
  final l10n = context.l10n;
  return showAdaptiveForm<String>(
    size: FormSize.large,
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AdaptiveDialog(
        title: Text(l10n.restoreMonoclesBackup),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.restoreBackupDescription),
            const SizedBox(height: 12),
            TextField(
              autofocus: true,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(labelText: l10n.migrationPassword),
              onChanged: (value) => update(() => password = value),
              onSubmitted: (value) {
                if (value.isNotEmpty) Navigator.pop(ctx, value);
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: password.isEmpty
                ? null
                : () => Navigator.pop(ctx, password),
            child: Text(l10n.restoreBackupAction),
          ),
        ],
      ),
    ),
  );
}
