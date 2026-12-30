// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_qr_code.dart';

class AccountIdentityCard extends StatelessWidget {
  const AccountIdentityCard({
    super.key,
    required this.account,
    required this.avatar,
    required this.shareUri,
    required this.enabled,
    this.serverName,
  });
  final Account account;
  final Widget avatar;
  final String shareUri;
  final bool enabled;
  final String? serverName;

  @override
  Widget build(BuildContext context) => ExpressiveEntrance(
    child: ExpressiveCard(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        children: [
          avatar,
          const SizedBox(height: 10),
          Text(
            account.label,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          AccountIdentityEditor(
            key: ValueKey(account.id),
            account: account,
            shareUri: shareUri,
            enabled: enabled,
            serverName: serverName,
          ),
        ],
      ),
    ),
  );
}

class AccountIdentityEditor extends StatefulWidget {
  const AccountIdentityEditor({
    super.key,
    required this.account,
    required this.shareUri,
    required this.enabled,
    this.serverName,
  });
  final Account account;
  final String shareUri;
  final bool enabled;
  final String? serverName;

  @override
  State<AccountIdentityEditor> createState() => _AccountIdentityEditorState();
}

class _AccountIdentityEditorState extends State<AccountIdentityEditor> {
  late final _name = TextEditingController(
    text: widget.serverName ?? widget.account.displayName,
  );
  bool _saving = false;

  @override
  void didUpdateWidget(AccountIdentityEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.serverName ?? oldWidget.account.displayName;
    final current = widget.serverName ?? widget.account.displayName;
    if (widget.account.id != oldWidget.account.id ||
        (current != previous && _name.text == previous)) {
      _name.text = current;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.shareUri));
    if (mounted) {
      AppNotice.of(context).info(context.l10n.copied);
    }
  }

  Future<void> _save() async {
    if (_saving || !widget.enabled) return;
    setState(() => _saving = true);
    var ok = false;
    try {
      ok = await accountHub.setDisplayName(widget.account.id, _name.text);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    final l10n = context.l10n;
    if (ok) {
      AppNotice.of(context).success(l10n.displayNameSaved);
    } else {
      AppNotice.of(context).error(l10n.displayNameSaveFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final enabled = widget.enabled && !_saving;
    final desktop = DesktopWindows.isTaskRoot(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SelectableText(widget.account.userId, textAlign: TextAlign.center),
        SizedBox(height: desktop ? 8 : 16),
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Balance the trailing copy action around the QR centre.
                if (desktop) const SizedBox(width: 40),
                AccountQrCode(data: widget.shareUri),
                IconButton(
                  constraints: desktop
                      ? const BoxConstraints.tightFor(width: 40, height: 40)
                      : null,
                  tooltip: l10n.copyUri,
                  onPressed: _copy,
                  icon: const Icon(Icons.copy_outlined),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: desktop ? 12 : 24),
        TextField(
          controller: _name,
          enabled: enabled,
          decoration: InputDecoration(labelText: l10n.displayName),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
        ),
        SizedBox(height: desktop ? 8 : 16),
        FilledButton(
          onPressed: enabled ? _save : null,
          child: _saving
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.save),
        ),
      ],
    );
  }
}
