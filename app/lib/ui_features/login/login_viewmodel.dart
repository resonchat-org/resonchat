// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/connect_failure_label.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/login_failure.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/connect_failure.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

/// Result of [LoginViewModel.connect] (navigation stays in the view).
class LoginResult {
  const LoginResult.ok({this.chooseXmppEncryption = false}) : _label = null;
  LoginResult.xmpp(XmppConnectFailure? error)
    : chooseXmppEncryption = false,
      _label = ((l10n) => connectFailureLabel(l10n, error));
  LoginResult.matrix(MatrixLoginException error)
    : chooseXmppEncryption = false,
      _label = ((l10n) {
        final message = switch (error.failure) {
          MatrixLoginFailure.discovery => l10n.matrixDiscoveryFailed,
          MatrixLoginFailure.insecure => l10n.connectTls,
          MatrixLoginFailure.unreachable => l10n.connectUnreachable,
          MatrixLoginFailure.unsupported => l10n.matrixPasswordUnsupported,
          MatrixLoginFailure.rejected => l10n.matrixLoginRejected,
          MatrixLoginFailure.limited => l10n.matrixLoginLimited,
          MatrixLoginFailure.login => l10n.matrixLoginFailed,
          MatrixLoginFailure.wrongAccount => l10n.matrixWrongAccount,
          MatrixLoginFailure.device => l10n.matrixDeviceFailed,
          MatrixLoginFailure.session => l10n.matrixSessionFailed,
          MatrixLoginFailure.sync => l10n.matrixSyncFailed,
        };
        return error.code == null ? message : '$message (${error.code})';
      });

  final bool chooseXmppEncryption;
  final String Function(AppLocalizations)? _label;
  bool get success => _label == null;
  String message(AppLocalizations l10n) => _label?.call(l10n) ?? '';
}

/// Login / add-account commands.
class LoginViewModel extends Notifier<void> {
  final _log = Logger('LoginViewModel');

  @override
  void build() {}

  /// Authenticates and wires session providers. Caller navigates on success.
  Future<LoginResult> connect({
    ProtocolId protocol = ProtocolId.xmpp,
    required String jid,
    required String password,
    String? host,
    Future<void> Function(AccountDatabase db, StoredAccount account)?
    beforeConnect,
  }) async {
    try {
      final hub = ref.read(accountHubProvider);
      // Count stored accounts, including disabled ones, before login adds one.
      final firstXmpp =
          protocol == ProtocolId.xmpp &&
          !hub.accounts.any((account) => account.protocol == ProtocolId.xmpp);
      final ok = await hub.addAndConnect(
        protocol == ProtocolId.matrix
            ? MatrixConfig.login(jid, password, host: host)
            : XmppConfig(
                jid.trim(),
                password,
                host == null || host.trim().isEmpty ? null : host.trim(),
              ),
        beforeConnect: beforeConnect,
      );
      if (!ok) {
        return protocol == ProtocolId.matrix
            ? LoginResult.matrix(
                const MatrixLoginException(MatrixLoginFailure.session),
              )
            : LoginResult.xmpp(hub.xmppProtocol.lastConnectFailure);
      }
      return LoginResult.ok(
        chooseXmppEncryption: firstXmpp && await _needsEncryptionChoice(),
      );
    } on MatrixLoginException catch (failure) {
      return LoginResult.matrix(failure);
    } catch (e, stack) {
      _log.severe('Login failed (${e.runtimeType})', null, stack);
      return protocol == ProtocolId.matrix
          ? LoginResult.matrix(
              const MatrixLoginException(MatrixLoginFailure.session),
            )
          : LoginResult.xmpp(XmppConnectFailure.unknown);
    }
  }

  Future<bool> _needsEncryptionChoice() async {
    // A saved default survives removal of the last XMPP account.
    try {
      return await ref
              .read(globalDatabaseProvider)
              .preferencesDao
              .storedGlobalTrack() ==
          null;
    } catch (error, stack) {
      // A preferences error must not turn a completed login into a failure.
      _log.warning(
        'Could not read default encryption (${error.runtimeType})',
        null,
        stack,
      );
      return false;
    }
  }
}

final loginViewModelProvider = NotifierProvider<LoginViewModel, void>(
  LoginViewModel.new,
);
