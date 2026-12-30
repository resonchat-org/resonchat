// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';

Future<String?> showAppLockPasswordSheet(
  BuildContext context, {
  required bool current,
}) => showAdaptiveForm<String>(
  context: context,
  builder: (_) => _PasswordForm(current: current),
);

class PasswordLockPage extends StatelessWidget {
  const PasswordLockPage({super.key, required this.onUnlocked});
  final VoidCallback onUnlocked;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: _PasswordForm(onUnlocked: onUnlocked),
          ),
        ),
      ),
    ),
  );
}

class _PasswordForm extends StatefulWidget {
  const _PasswordForm({this.current = false, this.onUnlocked});
  final bool current;
  final VoidCallback? onUnlocked;

  @override
  State<_PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends State<_PasswordForm> {
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _busy = false;
  String? _error;
  bool get _creating => !widget.current && widget.onUnlocked == null;

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l = context.l10n;
    final value = _password.text;
    if (value.isEmpty) {
      setState(() => _error = l.passwordRequired);
      return;
    }
    if (_creating) {
      if (passwordIssue(value) case final issue?) {
        setState(
          () => _error = issue == PasswordIssue.length
              ? l.appLockPasswordInvalid
              : l.appLockPasswordCommon,
        );
        return;
      }
      if (LockMethod.password.input(value) !=
          LockMethod.password.input(_confirmation.text)) {
        setState(() => _error = l.passwordMismatch);
        return;
      }
    }
    final unlocked = widget.onUnlocked;
    if (unlocked == null) {
      Navigator.of(context).pop(value);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    _password.clear();
    try {
      final ok = await AppLock.instance.tryUnlock(value);
      if (!mounted) return;
      if (ok) {
        unlocked();
      } else {
        setState(() => _error = l.appLockWrongPassword);
      }
    } catch (_) {
      if (mounted) setState(() => _error = l.operationFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final unlocking = widget.onUnlocked != null;
    final fields = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_creating) ...[
          Text(l.appLockPasswordHint, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
        ],
        _PasswordField(
          controller: _password,
          label: _creating
              ? l.newPassword
              : widget.current
              ? l.currentPassword
              : l.password,
          autofocus: true,
          readOnly: _busy,
          submit: _creating ? null : _submit,
        ),
        if (_creating) ...[
          const SizedBox(height: 16),
          _PasswordField(
            controller: _confirmation,
            label: l.confirmPassword,
            submit: _submit,
          ),
        ],
        if (_error case final error?) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
      ],
    );
    if (!unlocking) {
      return AdaptiveDialog(
        title: Text(widget.current ? l.appLock : l.appLockPasswordSet),
        content: fields,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: _submit,
            child: Text(widget.current ? l.nextAction : l.save),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(
          Icons.lock_outline_rounded,
          size: 48,
          color: theme.colorScheme.primary,
        ),
        const SizedBox(height: 16),
        Text(
          l.appName,
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 24),
        fields,
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    semanticsLabel: l.appLockUnlock,
                  ),
                )
              : Text(l.appLockUnlock),
        ),
      ],
    );
  }
}

class _PasswordField extends StatefulWidget {
  const _PasswordField({
    required this.controller,
    required this.label,
    this.autofocus = false,
    this.readOnly = false,
    this.submit,
  });
  final TextEditingController controller;
  final String label;
  final bool autofocus, readOnly;
  final VoidCallback? submit;

  @override
  State<_PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<_PasswordField> {
  bool _hidden = true;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return TextField(
      controller: widget.controller,
      readOnly: widget.readOnly,
      autofocus: widget.autofocus,
      obscureText: _hidden,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: null,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      textInputAction: widget.submit == null
          ? TextInputAction.next
          : TextInputAction.done,
      onSubmitted: widget.submit == null ? null : (_) => widget.submit!(),
      decoration: InputDecoration(
        labelText: widget.label,
        border: const OutlineInputBorder(),
        suffixIcon: IconButton(
          tooltip: _hidden ? l.showPassword : l.hidePassword,
          icon: Icon(
            _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
          onPressed: () => setState(() => _hidden = !_hidden),
        ),
      ),
    );
  }
}
