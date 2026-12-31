// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/migration_file_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/migration_file_web.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';

/// Keeps the verified header and the matching stream together until sign-in.
class PendingBackupRestore {
  PendingBackupRestore._(this.protocol, this.userId, this._input, this._delete);

  final ProtocolId protocol;
  final String userId;
  final MigrationInput _input;
  final Future<void> Function()? _delete;
  bool _closed = false;
  bool _started = false;

  bool get replacesIdentity => _input.header['identity'] == true;

  bool matches(ProtocolId protocol, String userId) =>
      protocol == this.protocol &&
      this.userId ==
          (protocol == ProtocolId.xmpp
              ? XmppConfig.normalize(userId)
              : userId.trim());

  Future<int> restore(
    AccountHub hub,
    StoredAccount account, {
    MediaStore? media,
  }) async {
    if (_closed || _started) throw StateError('Backup already consumed');
    if (account.identity != (protocol, userId)) throw const FormatException();
    _started = true;
    return hub.migrateOffline(
      account,
      (db) => _input.restore(db, account, media: media),
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _input.close();
    } finally {
      await _delete?.call();
    }
  }
}

/// Open each import once. CEB already stages authenticated rows internally.
Future<PendingBackupRestore> stageBackupRestore(
  Stream<Uint8List> source,
  String password, {
  required MigrationFormat format,
}) async {
  if (!format.hasAccountIdentity ||
      format.requiresPassword && password.isEmpty) {
    throw const FormatException();
  }
  final staged = switch (format) {
    MigrationFormat.native => await stageMigration(source),
    MigrationFormat.fluffy => await stageEncryptedMigration(source),
    MigrationFormat.ceb => null,
    MigrationFormat.megolm => throw const FormatException(),
  };
  MigrationInput? input;
  try {
    input = await MigrationInput.open(
      staged?.read() ?? source,
      password,
      format: format,
    );
    final user = input.header['user'];
    if (user is! String) throw const FormatException();
    // MigrationInput.restore requires the exact stored ID. Only normalize
    // user-typed credentials, never silently rewrite a backup's destination.
    final protocol = switch (input.header['protocol']) {
      'xmpp'
          when completeJidCandidate(user) != null &&
              XmppConfig.normalize(user) == user =>
        ProtocolId.xmpp,
      'matrix' when MatrixConfig.validUserId(user) => ProtocolId.matrix,
      _ => throw const FormatException(),
    };
    return PendingBackupRestore._(protocol, user, input, staged?.delete);
  } catch (_) {
    try {
      await input?.close();
    } finally {
      await staged?.delete();
    }
    rethrow;
  }
}
