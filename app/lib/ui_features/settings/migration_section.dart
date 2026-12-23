// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/platform/migration_file_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/migration_file_web.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/settings/migration_dialog.dart';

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
  String? _progress;

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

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
      _message(l.migrationEmpty);
      return;
    }
    final options = await migrationDialog(
      context,
      hub.accounts,
      exporting: true,
    );
    if (options == null || !mounted) return;
    final total = options.accounts.length;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    var saved = 0;
    final failed = <String>[];
    // Keep only one account offline and write one file at a time.
    for (final (index, account) in options.accounts.indexed) {
      if (!mounted) return;
      final progress = '${index + 1}/$total · ${account.userId}';
      setState(() => _progress = progress);
      try {
        final completed = await hub.migrateOffline(account, (db) async {
          final bytes = exportMigration(
            db,
            account,
            options.password,
            identity: options.identity,
            attachments: options.attachments,
          );
          if (!mounted) return false;
          return saveMigrationFile(
            'resonchat-$stamp-${index + 1}.resonbackup',
            '${l.migrationExport} · $progress',
            bytes,
            () async {
              if (!mounted) return false;
              return await showAdaptiveForm<bool>(
                    size: FormSize.large,
                    context: context,
                    builder: (ctx) => AdaptiveDialog(
                      title: Text(progress),
                      content: Text(l.migrationDownloadCheck),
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
    _message(
      [
        l.migrationExportDone(saved, total),
        if (saved > 0 && options.identity) l.migrationSaved,
        if (failed.isNotEmpty) l.migrationExportFailed(failed.join(', ')),
      ].join('\n'),
    );
  }

  Future<void> _import() async {
    final l = context.l10n;
    final hub = ref.read(accountHubProvider);
    if (hub.sessions.isEmpty) {
      _message(l.migrationNoMatch);
      return;
    }
    ByteReader? input;
    MigrationInput? migration;
    StagedRows? keys;
    try {
      final picked = await FilePicker.pickFile(
        webOptions: migrationPickerOptions,
      );
      if (picked == null || !mounted) return;
      final reader = input = ByteReader(picked.readAsByteStream());
      final prefix = await reader.read(10);
      final format = detect(prefix);
      Stream<Uint8List> source() async* {
        yield prefix;
        yield* reader.remaining();
      }

      if (!mounted) return;
      final credentials = format == MigrationFormat.fluffy
          ? null
          : await migrationDialog(context, const []);
      if (format != MigrationFormat.fluffy && credentials == null) return;
      final password = credentials?.password ?? '';
      late final Json data;
      if (format == MigrationFormat.megolm) {
        keys = await StagedRows.megolm(source(), password);
        data = {'protocol': 'matrix'};
      } else {
        migration = await MigrationInput.open(
          source(),
          password,
          format: format,
        );
        data = migration.header;
      }
      if (!mounted) return;
      final accounts = hub.accounts
          .where(
            (a) =>
                a.enabled &&
                hub.session(a.id) != null &&
                a.protocol.name == data['protocol'] &&
                (format == MigrationFormat.megolm || a.userId == data['user']),
          )
          .toList();
      if (accounts.isEmpty) {
        _message(l.migrationNoMatch);
        return;
      }
      final target = await showAdaptiveForm<StoredAccount>(
        size: FormSize.large,
        context: context,
        builder: (ctx) => AdaptiveDialog(
          title: Text(l.migrationImportTitle),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  format == MigrationFormat.megolm
                      ? l.migrationKeys
                      : data['identity'] == true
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
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l.cancel),
            ),
          ],
        ),
      );
      if (target == null || !mounted) return;
      final count = format == MigrationFormat.megolm
          ? await importMegolm(
              (hub.session(target.id) as MatrixSession).client,
              keys!.read,
            )
          : await hub.migrateOffline(
              target,
              (db) => migration!.restore(db, target),
            );
      _message(l.migrationImportDone(count));
    } catch (_) {
      _message(l.migrationImportFailed(l.migrationError));
    } finally {
      await keys?.close();
      await migration?.close();
      await input?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.l10n;
    return ExpressiveGroup(
      children: [
        ListTile(
          leading: const Icon(Icons.save_alt),
          title: Text(l.migrationExport),
          subtitle: Text(_progress ?? l.migrationExportSummary),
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
