// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// First-run login, or "add account" from Manage Accounts (Conversations
// EditAccountActivity). The form itself is never a multi-account switcher.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/migration/backup_restore.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/widgets/loading_overlay.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/login/account_form.dart';
import 'package:resonchat/ui_features/login/auth_layout.dart';
import 'package:resonchat/ui_features/login/backup_restore.dart';
import 'package:resonchat/ui_features/login/login_viewmodel.dart';
import 'package:resonchat/ui_features/login/register_page.dart';
import 'package:resonchat/ui_features/settings/settings_viewmodel.dart';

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
    this.pendingRestore,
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

  /// A backup validated from onboarding and awaiting sign-in.
  final PendingBackupRestore? pendingRestore;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage>
    with BackupRestoreAction {
  final _userId = TextEditingController();
  final _password = TextEditingController();
  final _host = TextEditingController();
  bool _connecting = false;
  bool get _busy => _connecting || importingBackup;
  LoginResult? _error;
  PendingBackupRestore? _pendingRestore;

  @override
  void initState() {
    super.initState();
    _pendingRestore = widget.pendingRestore;
    _protocol =
        _pendingRestore?.protocol ?? widget.initialProtocol ?? ProtocolId.xmpp;
    _userId.text = _pendingRestore?.userId ?? widget.initialUserId ?? '';
    if (widget.initialPassword case final password?) {
      _password.text = password;
    }
    if (widget.initialHost case final host?) _host.text = host;
    _userId.addListener(_credentialsChanged);
    _password.addListener(_credentialsChanged);
    _host.addListener(_credentialsChanged);
    if (widget.addAccountMode || _pendingRestore != null) return;
    if (!widget.autoConnect) {
      final smoke = smokeCredentials();
      if (smoke == null) return;
      _userId.text = smoke.jid;
      _password.text = smoke.password;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _connect(fromRegistration: widget.autoConnect);
    });
  }

  void _credentialsChanged() => setState(() => _error = null);

  ProtocolId _protocol = ProtocolId.xmpp;
  bool get _matrix => _protocol == ProtocolId.matrix;
  bool get _validId => _matrix
      ? MatrixConfig.validUserId(_userId.text.trim())
      : completeJidCandidate(_userId.text) != null;
  bool get _matchesRestore =>
      _pendingRestore == null ||
      _pendingRestore!.matches(_protocol, _userId.text);
  bool get _canConnect =>
      !_busy &&
      _validId &&
      _matchesRestore &&
      !invalidHost(_protocol, _host.text) &&
      _password.text.isNotEmpty;

  @override
  void dispose() {
    final pending = _pendingRestore;
    _pendingRestore = null;
    if (pending != null) unawaited(pending.close());
    _userId.dispose();
    _password.dispose();
    _host.dispose();
    super.dispose();
  }

  Future<void> _connect({bool fromRegistration = false}) async {
    if (!_canConnect) return;
    final pending = _pendingRestore;
    final restoringBeforeConnect = pending?.protocol == ProtocolId.xmpp
        ? pending
        : null;
    setState(() {
      _connecting = true;
      _error = null;
    });
    var restoredCount = 0;
    final result = await ref
        .read(loginViewModelProvider.notifier)
        .connect(
          protocol: _protocol,
          jid: _userId.text,
          password: _password.text,
          host: _host.text,
          beforeConnect: restoringBeforeConnect == null
              ? null
              : (db, account) async {
                  restoredCount = await restoringBeforeConnect.restoreInto(
                    db,
                    account,
                  );
                },
        );
    if (!mounted) return;
    if (!result.success) {
      setState(() {
        _connecting = false;
        _error = result;
      });
      if (fromRegistration) {
        AppNotice.of(context).success(context.l10n.registrationCreated);
      }
      return;
    }
    if (pending != null) {
      _pendingRestore = null;
      final l10n = context.l10n;
      if (restoringBeforeConnect != null) {
        try {
          if (mounted) {
            AppNotice.of(context)
                .success(l10n.migrationImportDone(restoredCount));
          }
        } finally {
          await pending.close();
        }
      } else {
        final hub = ref.read(accountHubProvider);
        final account = hub.accounts
            .where((a) => a.enabled && pending.matches(a.protocol, a.userId))
            .firstOrNull;
        try {
          if (account == null) throw StateError('Account unavailable');
          final count = await pending.restore(hub, account);
          if (mounted) {
            AppNotice.of(context).success(l10n.migrationImportDone(count));
          }
        } catch (_) {
          if (mounted) {
            AppNotice.of(context)
                .error(l10n.migrationImportFailed(l10n.migrationError));
          }
        } finally {
          await pending.close();
        }
      }
      if (!mounted) return;
    }
    if (result.chooseXmppEncryption) {
      await _chooseDefaultEncryption();
      if (!mounted) return;
    }
    setState(() => _connecting = false);
    _finish();
  }

  Future<void> _chooseDefaultEncryption() async {
    final choice = await showAdaptiveForm<Track>(
      context: context,
      size: FormSize.large,
      barrierDismissible: false,
      builder: (_) => const _DefaultEncryptionDialog(),
    );
    if (choice == null || !mounted) return;
    try {
      await ref
          .read(settingsViewModelProvider.notifier)
          .setGlobalEncryption(choice);
    } catch (_) {
      if (!mounted) return;
      AppNotice.of(context).error(context.l10n.defaultEncryptionSaveFailed);
    }
  }

  void _finish() {
    if (widget.addAccountMode) {
      DesktopWindows.finish(context);
    } else {
      Navigator.of(context).pushNamedAndRemoveUntil('/chats', (_) => false);
    }
  }

  void _prepareRestore(PendingBackupRestore pending) {
    final previous = _pendingRestore;
    if (previous != null) unawaited(previous.close());
    setState(() {
      _pendingRestore = pending;
      _protocol = pending.protocol;
      _error = null;
    });
    _userId.text = pending.userId;
    _password.clear();
    _host.clear();
    AppNotice.of(context).info(context.l10n.restoreBackupReady(pending.userId));
  }

  void _clearPendingRestore() {
    final pending = _pendingRestore;
    if (pending == null) return;
    setState(() => _pendingRestore = null);
    unawaited(pending.close());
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
    return Stack(
      children: [
        AuthPageScaffold(
          title: widget.addAccountMode && !inWindow ? l10n.addAccount : null,
          topAligned: inWindow || widget.addAccountMode,
          child: AccountForm(
            protocol: _protocol,
            host: _host,
            busy: _busy,
            addAccountMode: widget.addAccountMode,
            error: _error?.message(l10n),
            label: _connecting ? l10n.connecting : l10n.connect,
            submit: _canConnect ? _connect : null,
            footer: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextButton(
                  onPressed: _busy ? null : _createAccount,
                  child: Text(l10n.createAccount),
                ),
                restoreBackupButton(
                  enabled: !_connecting,
                  onPending: _prepareRestore,
                  onImported: _finish,
                ),
              ],
            ),
            fields: [
              if (!inWindow || widget.addAccountMode)
                AuthHeader(
                  title: l10n.loginWelcome,
                  subtitle: l10n.loginSubtitle,
                ),
              if (_pendingRestore case final pending?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    key: const ValueKey('pending-backup-restore'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.restore),
                    title: Text(l10n.restoreBackupPending(pending.userId)),
                    subtitle: pending.replacesIdentity
                        ? Text(l10n.migrationReplace)
                        : null,
                    trailing: IconButton(
                      tooltip: l10n.cancel,
                      onPressed: _busy ? null : _clearPendingRestore,
                      icon: const Icon(Icons.close),
                    ),
                  ),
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
                    : (value) {
                        if (value.single == _protocol) return;
                        _clearPendingRestore();
                        setState(() {
                          _protocol = value.single;
                          _userId.clear();
                          _password.clear();
                          _host.clear();
                          _error = null;
                        });
                      },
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
                      : _pendingRestore != null && _validId && !_matchesRestore
                      ? l10n.restoreBackupMismatch(_pendingRestore!.userId)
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
        ),
        if (backupImportWorking)
          Positioned.fill(
            child: LoadingOverlay(semanticsLabel: l10n.migrationImporting),
          ),
      ],
    );
  }
}

class _DefaultEncryptionDialog extends StatelessWidget {
  const _DefaultEncryptionDialog();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return AdaptiveDialog(
      title: Text(l10n.chooseDefaultEncryption),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.xmppEncryptionRisk),
          const SizedBox(height: 16),
          Text(l10n.xmppPqRecommendation, style: theme.textTheme.titleSmall),
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: theme.colorScheme.tertiary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.xmppPqExperimentalTitle,
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(l10n.xmppPqExperimentalBody),
          const SizedBox(height: 12),
          Text(
            l10n.changeDefaultEncryptionHint,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, Track.omemo),
          child: Text(l10n.keepStandardOmemo),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, Track.pqOmemo),
          child: Text(l10n.useRecommendedPq),
        ),
      ],
    );
  }
}
