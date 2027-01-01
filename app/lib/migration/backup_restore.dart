// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/migration.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/migration_file_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/migration_file_web.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';

/// Keeps the verified header and the matching stream together until sign-in.
class PendingBackupRestore {
  PendingBackupRestore._(
    this.protocol,
    this.userId,
    this.replacesIdentity,
    this._source,
    this._password,
    this._format,
    this._delete,
  );

  final ProtocolId protocol;
  final String userId;
  final bool replacesIdentity;
  final Stream<Uint8List> Function() _source;
  final String _password;
  final MigrationFormat _format;
  final Future<void> Function()? _delete;
  bool _closed = false;
  bool _restoring = false;
  bool _started = false;

  bool matches(ProtocolId protocol, String userId) =>
      protocol == this.protocol &&
      this.userId ==
          (protocol == ProtocolId.xmpp
              ? XmppConfig.normalize(userId)
              : userId.trim());

  Future<int> _restoreInto(
    AccountDatabase db,
    StoredAccount account, {
    MediaStore? media,
  }) async {
    if (_closed) throw StateError('Backup already closed');
    if (_restoring) throw StateError('Backup already being restored');
    if (account.identity != (protocol, userId)) throw const FormatException();
    _restoring = true;
    MigrationInput? input;
    try {
      input = await MigrationInput.open(_source(), _password, format: _format);
      return await input.restore(db, account, media: media);
    } finally {
      _restoring = false;
      await input?.close();
    }
  }

  /// Restores into an account database that is not connected yet.
  Future<int> restoreInto(
    AccountDatabase db,
    StoredAccount account, {
    MediaStore? media,
  }) => _restoreInto(db, account, media: media);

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
      (db) => _restoreInto(db, account, media: media),
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _delete?.call();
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
  final staged = await stageMigration(source);
  MigrationInput? probe;
  try {
    probe = await MigrationInput.open(staged.read(), password, format: format);
    final header = probe.header;
    final user = header['user'];
    if (user is! String) throw const FormatException();
    // MigrationInput.restore requires the exact stored ID. Only normalize
    // user-typed credentials, never silently rewrite a backup's destination.
    final protocol = switch (header['protocol']) {
      'xmpp'
          when completeJidCandidate(user) != null &&
              XmppConfig.normalize(user) == user =>
        ProtocolId.xmpp,
      'matrix' when MatrixConfig.validUserId(user) => ProtocolId.matrix,
      _ => throw const FormatException(),
    };
    final replacesIdentity = header['identity'] == true;
    await probe.close();
    probe = null;
    return PendingBackupRestore._(
      protocol,
      user,
      replacesIdentity,
      staged.read,
      password,
      format,
      staged.delete,
    );
  } catch (_) {
    try {
      await probe?.close();
    } finally {
      await staged.delete();
    }
    rethrow;
  }
}
