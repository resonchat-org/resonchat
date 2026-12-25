// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// First-run login, or "add account" from Manage Accounts (Conversations
// EditAccountActivity). The form itself is never a multi-account switcher.

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/login/account_form.dart';
import 'package:resonchat/ui_features/login/auth_layout.dart';
import 'package:resonchat/ui_features/login/login_viewmodel.dart';
import 'package:resonchat/ui_features/login/register_page.dart';

/// Parsed `--dart-define` credentials, or null when unset.
({String jid, String password})? smokeCredentials() {
  if (!kDebugMode) return null;
  const raw = String.fromEnvironment('RESONCHAT_SMOKE');
  if (raw.isEmpty) return null;
  final split = raw.indexOf(':');
  if (split <= 0) return null;
  return (jid: raw.substring(0, split), password: raw.substring(split + 1));
}

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({
    super.key,
    this.addAccountMode = false,
    this.initialProtocol,
    this.initialUserId,
    this.initialPassword,
    this.initialHost,
    this.autoConnect = false,
  });

  /// When true, opened from Manage Accounts → Add account.
  final bool addAccountMode;

  /// Prefills used after onboarding creates an account so the user can
  /// continue straight into the first sign-in.
  final ProtocolId? initialProtocol;
  final String? initialUserId;
  final String? initialPassword;
  final String? initialHost;

  /// Runs the first sign-in automatically after onboarding registration.
  final bool autoConnect;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _userId = TextEditingController();
  final _password = TextEditingController();
  final _host = TextEditingController();
  bool _busy = false;
  bool _smokeRan = false;
  LoginResult? _error;

  @override
  void initState() {
    super.initState();
    _protocol = widget.initialProtocol ?? ProtocolId.xmpp;
    if (widget.initialUserId case final userId?) _userId.text = userId;
    if (widget.initialPassword case final password?) {
      _password.text = password;
    }
    if (widget.initialHost case final host?) _host.text = host;
    _userId.addListener(_credentialsChanged);
    _password.addListener(_credentialsChanged);
    _host.addListener(_credentialsChanged);
    if (widget.addAccountMode) return;
    if (widget.autoConnect) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _smokeRan) return;
        _smokeRan = true;
        _connect(fromRegistration: true);
      });
      return;
    }
    final smoke = smokeCredentials();
    if (smoke != null) {
      _userId.text = smoke.jid;
      _password.text = smoke.password;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _smokeRan) return;
        _smokeRan = true;
        _connect();
      });
    }
  }

  void _credentialsChanged() => setState(() => _error = null);

  ProtocolId _protocol = ProtocolId.xmpp;
  bool get _matrix => _protocol == ProtocolId.matrix;
  bool get _validId => _matrix
      ? MatrixConfig.validUserId(_userId.text.trim())
      : completeJidCandidate(_userId.text) != null;
  bool get _canConnect =>
      !_busy &&
      _validId &&
      !invalidHost(_protocol, _host.text) &&
      _password.text.isNotEmpty;

  @override
  void dispose() {
    _userId.dispose();
    _password.dispose();
    _host.dispose();
    super.dispose();
  }

  Future<void> _connect({bool fromRegistration = false}) async {
    if (!_canConnect) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await ref
        .read(loginViewModelProvider.notifier)
        .connect(
          protocol: _protocol,
          jid: _userId.text,
          password: _password.text,
          host: _host.text,
        );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!result.success) _error = result;
    });
    if (!result.success) {
      if (fromRegistration) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.registrationCreated)),
        );
      }
      return;
    }
    if (widget.addAccountMode) {
      DesktopWindows.finish(context);
    } else {
      Navigator.of(context).pushNamedAndRemoveUntil('/chats', (_) => false);
    }
  }

  Future<void> _createAccount() async {
    final result = await AppNavigator.of(context)
        .openTaskForResult<RegisteredAccount>(
          DesktopTask.register,
          (_) => RegisterPage(
            protocol: _protocol,
            addAccountMode: widget.addAccountMode,
            initialHost: _host.text,
            initialAddress: _validId ? _userId.text.trim() : null,
          ),
        );
    if (!mounted || result == null) return;
    _userId.text = result.userId;
    _password.text = result.password;
    _host.text = result.host;
    await _connect(fromRegistration: true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inWindow = DesktopWindows.isTaskRoot(context);
    return AuthPageScaffold(
      title: widget.addAccountMode && !inWindow ? l10n.addAccount : null,
      topAligned: inWindow || widget.addAccountMode,
      child: AccountForm(
        protocol: _protocol,
        host: _host,
        busy: _busy,
        addAccountMode: widget.addAccountMode,
        error: _error?.message(l10n),
        label: _busy ? l10n.connecting : l10n.connect,
        submit: _canConnect ? _connect : null,
        footer: TextButton(
          onPressed: _busy ? null : _createAccount,
          child: Text(l10n.createAccount),
        ),
        fields: [
          if (!inWindow)
            AuthHeader(
              welcome: widget.addAccountMode ? null : l10n.loginWelcome,
              subtitle: l10n.loginSubtitle,
            ),
          SegmentedButton<ProtocolId>(
            segments: [
              ButtonSegment(
                value: ProtocolId.xmpp,
                label: Text(l10n.protocolXmpp),
              ),
              ButtonSegment(
                value: ProtocolId.matrix,
                label: Text(l10n.protocolMatrix),
              ),
            ],
            selected: {_protocol},
            onSelectionChanged: _busy
                ? null
                : (value) => setState(() {
                    _protocol = value.single;
                    _userId.clear();
                    _password.clear();
                    _host.clear();
                    _error = null;
                  }),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _userId,
            enabled: !_busy,
            decoration: authInputDecoration(
              icon: Icons.alternate_email,
              labelText: _matrix ? l10n.matrixUserId : l10n.jid,
              hintText: _matrix ? l10n.matrixIdHint : l10n.jidHint,
              errorText: _userId.text.trim().isNotEmpty && !_validId
                  ? (_matrix ? l10n.matrixInvalidId : l10n.invalidJid)
                  : null,
            ),
            textInputAction: TextInputAction.next,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            enableSuggestions: false,
          ),
          const SizedBox(height: 12),
          AccountPasswordField(
            controller: _password,
            label: l10n.password,
            onSubmitted: (_) => _connect(),
          ),
        ],
      ),
    );
  }
}
