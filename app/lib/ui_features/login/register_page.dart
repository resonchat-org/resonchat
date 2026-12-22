// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/registration.dart';
import 'package:resonchat/protocols/xmpp/connection/registration.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/ui_features/login/account_form.dart';
import 'package:resonchat/ui_features/login/auth_chrome.dart';
import 'package:resonchat/ui_features/login/matrix/registration_dialogs.dart';

typedef RegisteredAccount = ({String userId, String password, String host});

class RegisterPage extends StatefulWidget {
  const RegisterPage({
    super.key,
    required this.protocol,
    required this.addAccountMode,
    this.initialHost = '',
    this.initialAddress,
  });
  final ProtocolId protocol;
  final bool addAccountMode;
  final String initialHost;
  final String? initialAddress;

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  bool get _matrix => widget.protocol == ProtocolId.matrix;
  late final _providers = _matrix
      ? ['matrix.org']
      : (List.of(kPublicXmppProviders)..shuffle());
  late final _server = TextEditingController(text: _providers.first);
  late final _host = TextEditingController(text: widget.initialHost);
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _registering = false;
  bool _fetching = false;
  bool get _busy => _registering || _fetching;
  String? _error;
  Uri? _redirect;
  List<TextEditingController> get _fields => [
    _server,
    _username,
    _password,
    _confirm,
    _host,
  ];

  @override
  void initState() {
    super.initState();
    final id = widget.initialAddress;
    if (id != null) {
      final separator = id.indexOf(_matrix ? ':' : '@');
      if (separator > 0) {
        _server.text = id.substring(separator + 1);
        _username.text = id.substring(_matrix ? 1 : 0, separator);
      }
    }
    for (final field in _fields) {
      field.addListener(_changed);
    }
  }

  void _changed() => setState(() {
    _error = null;
    _redirect = null;
  });

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  String get _user => _username.text.trim();
  String get _domain => _server.text.trim().toLowerCase();
  String? get _address {
    if (_user.isEmpty || _domain.isEmpty) return null;
    if (!_matrix) return completeJidCandidate('$_user@$_domain');
    final server = MatrixConfig.parseServer(_domain);
    if (server == null ||
        server.path.isNotEmpty ||
        _domain.contains('://') ||
        _domain.contains('@')) {
      return null;
    }
    final id = '@$_user:$_domain';
    return MatrixConfig.validUserId(id) ? id : null;
  }

  Future<void> _fetchProviders() async {
    setState(() {
      _fetching = true;
      _error = null;
    });
    try {
      final names = await fetchPublicXmppProviders();
      if (!mounted) return;
      _providers
        ..clear()
        ..addAll(names)
        ..shuffle();
    } catch (_) {
      if (mounted) _error = context.l10n.refreshProvidersFailed;
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<RegisteredAccount?> _create(
    String id,
    String password,
    String host,
  ) async {
    if (_matrix) {
      final account = await registerMatrixAccount(
        MatrixConfig.login(id, password, host: host),
        MatrixRegistrationDialogs(context),
      );
      if (account == null) return null;
      return (
        userId: account.userId,
        password: password,
        host: account.server.toString(),
      );
    }
    final l10n = context.l10n;
    var cancelled = false;
    final result = await registerAccount(
      jid: id,
      password: password,
      host: host.isEmpty ? null : host,
      onCaptcha: (challenge) async {
        if (!mounted) return null;
        final answer = await registrationInput(
          context,
          l10n.registrationCaptchaHint,
          image: Image.memory(
            Uint8List.fromList(challenge.captchaBytes),
            fit: BoxFit.contain,
          ),
        );
        cancelled = answer == null;
        return answer;
      },
      registrationFailedLabel: l10n.registrationFailed,
      registrationNotSupportedLabel: l10n.registrationNotSupported,
      registrationConflictLabel: l10n.registrationConflict,
      registrationPasswordWeakLabel: l10n.registrationPasswordTooWeak,
      registrationCaptchaLabel: l10n.registrationInvalidCaptcha,
      registrationPleaseWaitLabel: l10n.registrationPleaseWait,
    );
    if (!result.success) {
      if (cancelled) return null;
      _redirect = result.redirectUrl;
      _error = _redirect == null
          ? result.error ?? l10n.registrationFailed
          : l10n.registrationWebRequired(_redirect.toString());
      return null;
    }
    return (userId: id, password: password, host: host);
  }

  Future<void> _register() async {
    final id = _address;
    if (_busy || id == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _registering = true;
      _error = null;
      _redirect = null;
    });
    try {
      final result = await _create(id, _password.text, _host.text.trim());
      if (mounted && result != null) Navigator.pop(context, result);
    } on RegistrationFailure catch (failure) {
      if (mounted) _error = registrationFailureLabel(context.l10n, failure);
    } catch (_) {
      if (mounted) _error = context.l10n.registrationFailed;
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final address = _address;
    final invalidUser =
        _user.isNotEmpty &&
        (_matrix
            ? !RegExp(r'^[a-z0-9._=/+-]+$').hasMatch(_user)
            : _user.length < 3 ||
                  completeJidCandidate('$_user@example.org') == null);
    final mismatch =
        _confirm.text.isNotEmpty && _confirm.text != _password.text;
    final valid =
        address != null &&
        !invalidUser &&
        !invalidHost(widget.protocol, _host.text) &&
        _password.text.isNotEmpty &&
        _password.text == _confirm.text;
    return AuthPageScaffold(
      title: l10n.createAccount,
      showBack: true,
      child: AccountForm(
        protocol: widget.protocol,
        host: _host,
        busy: _busy,
        addAccountMode: widget.addAccountMode,
        label: _fetching
            ? l10n.refreshingProviders
            : _registering
            ? l10n.registering
            : l10n.createAccount,
        submit: valid ? _register : null,
        error: _error,
        footer: _redirect == null
            ? null
            : TextButton.icon(
                onPressed: () => openRegistrationLink(context, _redirect!),
                icon: const Icon(Icons.open_in_new),
                label: Text(l10n.openInBrowser),
              ),
        fields: [
          AuthHeader(
            icon: Icons.person_add_alt_1_outlined,
            title: l10n.createAccount,
            subtitle: _matrix ? l10n.protocolMatrix : l10n.registerSubtitle,
          ),
          TextField(
            controller: _server,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            keyboardType: TextInputType.url,
            decoration: authInputDecoration(
              context,
              icon: Icons.public,
              labelText: l10n.serverDomain,
              hintText: 'example.org',
              errorText:
                  _domain.isNotEmpty &&
                      _user.isNotEmpty &&
                      !invalidUser &&
                      address == null
                  ? (_matrix ? l10n.matrixInvalidId : l10n.invalidJid)
                  : null,
              suffixIcon: PopupMenuButton<String>(
                tooltip: l10n.serverProvider,
                icon: const Icon(Icons.arrow_drop_down),
                onSelected: (domain) {
                  if (domain.isEmpty) {
                    _fetchProviders();
                  } else {
                    _server.text = domain;
                  }
                },
                itemBuilder: (_) => [
                  if (!_matrix)
                    PopupMenuItem(
                      value: '',
                      child: Text(l10n.refreshProviders),
                    ),
                  for (final domain in _providers)
                    PopupMenuItem(value: domain, child: Text(domain)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _username,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            decoration: authInputDecoration(
              context,
              icon: Icons.alternate_email,
              labelText: l10n.username,
              hintText: 'alice',
              errorText: invalidUser
                  ? (_matrix
                        ? l10n.matrixInvalidUsername
                        : l10n.registrationInvalidUsername)
                  : null,
              helperText: address == null || invalidUser
                  ? null
                  : l10n.accountAddressPreview(address),
            ),
          ),
          const SizedBox(height: 12),
          AccountPasswordField(controller: _password, label: l10n.password),
          const SizedBox(height: 12),
          AccountPasswordField(
            controller: _confirm,
            label: l10n.confirmPassword,
            error: mismatch ? l10n.passwordMismatch : null,
            onSubmitted: (_) {
              if (valid) _register();
            },
          ),
        ],
      ),
    );
  }
}
