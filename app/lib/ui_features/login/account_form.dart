// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/settings/socks5_proxy_sheet.dart';

bool invalidHost(ProtocolId protocol, String host) =>
    protocol == ProtocolId.matrix &&
    host.trim().isNotEmpty &&
    MatrixConfig.parseServer(host) == null;

/// Shared layout and connection settings for sign-in and account creation.
class AccountForm extends StatefulWidget {
  const AccountForm({
    super.key,
    required this.protocol,
    required this.host,
    required this.busy,
    required this.addAccountMode,
    required this.submit,
    required this.label,
    required this.fields,
    this.error,
    this.footer,
  });

  final ProtocolId protocol;
  final TextEditingController host;
  final bool busy;
  final bool addAccountMode;
  final VoidCallback? submit;
  final String label;
  final List<Widget> fields;
  final String? error;
  final Widget? footer;

  @override
  State<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<AccountForm> {
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final proxy = appNetwork.config;
    final submit = widget.busy ? null : widget.submit;
    final form = AbsorbPointer(
      absorbing: widget.busy,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...widget.fields,
          const SizedBox(height: 12),
          TextField(
            controller: widget.host,
            enabled: !widget.busy,
            autocorrect: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => submit?.call(),
            decoration: authInputDecoration(
              icon: Icons.dns_outlined,
              labelText: l10n.hostOptional,
              errorText: invalidHost(widget.protocol, widget.host.text)
                  ? l10n.matrixInvalidHost
                  : null,
              helperText: kIsWeb && widget.protocol == ProtocolId.xmpp
                  ? l10n.hostOptionalWebHint
                  : null,
            ),
          ),
          if (!widget.addAccountMode && !kIsWeb) ...[
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(
                Icons.vpn_key_outlined,
                size: 20,
                color: proxy.enabled
                    ? Theme.of(context).colorScheme.primary
                    : null,
              ),
              minLeadingWidth: 20,
              horizontalTitleGap: 12,
              title: Text(l10n.socks5Proxy),
              subtitle: Text(
                proxy.enabled
                    ? '${proxy.host}:${proxy.port}'
                    : l10n.socks5ProxySummary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await showSocks5ProxySheet(context);
                if (mounted) setState(() {});
              },
            ),
          ],
          const SizedBox(height: 16),
          if (widget.error case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _AuthErrorBanner(message: error),
            ),
          FilledButton(onPressed: submit, child: Text(widget.label)),
          if (widget.footer case final footer?) ...[
            const SizedBox(height: 8),
            footer,
          ],
        ],
      ),
    );
    if (DesktopWindows.containsTask(context)) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: form,
      );
    }
    return ExpressiveCard(padding: const EdgeInsets.all(24), child: form);
  }
}

class AccountPasswordField extends StatefulWidget {
  const AccountPasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.onSubmitted,
    this.error,
  });
  final TextEditingController controller;
  final String label;
  final ValueChanged<String>? onSubmitted;
  final String? error;

  @override
  State<AccountPasswordField> createState() => _AccountPasswordFieldState();
}

class _AccountPasswordFieldState extends State<AccountPasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return TextField(
      controller: widget.controller,
      autocorrect: false,
      enableSuggestions: false,
      obscureText: _hidden,
      textInputAction: widget.onSubmitted == null
          ? TextInputAction.next
          : TextInputAction.done,
      onSubmitted: widget.onSubmitted,
      decoration: authInputDecoration(
        labelText: widget.label,
        errorText: widget.error,
        icon: Icons.lock_outline,
        suffixIcon: IconButton(
          tooltip: _hidden ? l10n.showPassword : l10n.hidePassword,
          icon: Icon(
            _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
          onPressed: () => setState(() => _hidden = !_hidden),
        ),
      ),
    );
  }
}

InputDecoration authInputDecoration({
  required String labelText,
  String? hintText,
  IconData? icon,
  Widget? suffixIcon,
  String? errorText,
  String? helperText,
}) {
  return InputDecoration(
    labelText: labelText,
    hintText: hintText,
    errorText: errorText,
    helperText: helperText,
    helperMaxLines: 3,
    errorMaxLines: 2,
    prefixIcon: icon == null ? null : Icon(icon, size: 20),
    suffixIcon: suffixIcon,
  );
}

class _AuthErrorBanner extends StatelessWidget {
  const _AuthErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(AppDimens.inputRadius),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 20, color: scheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.35,
                color: scheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
