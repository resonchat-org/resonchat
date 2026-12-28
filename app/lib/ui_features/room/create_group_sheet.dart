// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/room/invitee_picker.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';

/// Both protocols create private rooms from the same account and member picker.
Future<ChatRef?> showCreatePrivateGroupSheet(
  BuildContext context, {
  String? accountId,
  bool fixedAccount = false,
}) => showAdaptiveForm<ChatRef>(
  context: context,
  builder: (_) => _CreatePrivateGroupSheet(
    initialAccountId: accountId,
    fixedAccount: fixedAccount,
  ),
);

class _CreatePrivateGroupSheet extends ConsumerStatefulWidget {
  const _CreatePrivateGroupSheet({
    this.initialAccountId,
    required this.fixedAccount,
  });
  final bool fixedAccount;

  final String? initialAccountId;

  @override
  ConsumerState<_CreatePrivateGroupSheet> createState() =>
      _CreatePrivateGroupSheetState();
}

class _CreatePrivateGroupSheetState
    extends ConsumerState<_CreatePrivateGroupSheet> {
  final _name = TextEditingController();
  List<String>? _selected = const [];
  bool _busy = false;
  String? _error;
  String? _accountId;
  bool get _matrix =>
      _accountId != null && accountHub.session(_accountId!) is MatrixSession;

  @override
  void initState() {
    super.initState();
    _accountId = widget.fixedAccount
        ? widget.initialAccountId
        : defaultActionAccountId(preferred: widget.initialAccountId);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final invitees = _selected;
    if (_busy || invitees == null) return;
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(roomSetupProvider)
          .create(_accountId, _name.text.trim(), invitees: invitees);
      if (!mounted) return;
      if (result.chat case final chat?) {
        if (result.inviteFailure case final failure?) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(describeInviteFailure(l10n, failure))),
          );
        }
        Navigator.pop(context, chat);
        return;
      }
      _error = describeCreateError(l10n, result.error);
    } catch (error) {
      if (mounted) {
        _error = describeCreateError(l10n, error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AdaptiveDialog(
      title: Text(_matrix ? l10n.matrixCreateGroup : l10n.createPrivateGroup),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.fixedAccount)
            AccountActionPicker(
              selectedId: _accountId,
              enabled: !_busy,
              onChanged: (id) {
                setState(() {
                  _accountId = id;
                  _selected = const [];
                  _error = null;
                });
              },
            ),
          TextField(
            controller: _name,
            enabled: !_busy,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: l10n.groupChatName,
              hintText: l10n.optional,
            ),
            onSubmitted: (_) => unawaited(_create()),
          ),
          if (_accountId case final id?)
            InviteePicker(
              key: ValueKey(id),
              accountId: id,
              matrix: _matrix,
              excluded: {?accountHub.session(id)?.account.userId},
              enabled: !_busy,
              onChanged: (value) => setState(() => _selected = value),
            ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy || _selected == null
                ? null
                : () => unawaited(_create()),
            child: Text(_busy ? l10n.creatingRoom : l10n.create),
          ),
        ],
      ),
    );
  }
}
