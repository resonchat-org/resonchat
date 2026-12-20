// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui/accounts/account_action_picker.dart';
import 'package:resonchat/ui/room/room_setup_viewmodel.dart';
import 'package:resonchat/ui/theme.dart';

/// Both protocols create private rooms from the same account and member picker.
Future<ChatRef?> showCreatePrivateGroupSheet(
  BuildContext context, {
  String? accountId,
  bool fixedAccount = false,
}) => showModalBottomSheet<ChatRef>(
  context: context,
  isScrollControlled: true,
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
  final _selected = <String>{};
  List<Invitee> _roster = const [];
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
    unawaited(_loadRoster());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadRoster() async {
    final id = _accountId;
    if (id == null) return;
    final users = await ref.read(roomSetupProvider).invitees(id);
    if (mounted && _accountId == id) setState(() => _roster = users);
  }

  Future<void> _create() async {
    if (_busy) return;
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(roomSetupProvider)
          .create(_accountId, _name.text.trim(), invitees: _selected.toList());
      if (!mounted) return;
      if (result.chat case final chat?) {
        Navigator.pop(context, chat);
        return;
      }
      _error = describeCreateError(l10n, result.error);
    } catch (_) {
      if (mounted) {
        _error = _matrix ? l10n.matrixActionFailed : l10n.createGroupFailed('');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _matrix ? l10n.matrixCreateGroup : l10n.createPrivateGroup,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          if (!widget.fixedAccount)
            AccountActionPicker(
              selectedId: _accountId,
              enabled: !_busy,
              onChanged: (id) {
                setState(() {
                  _accountId = id;
                  _selected.clear();
                  _roster = const [];
                  _error = null;
                });
                unawaited(_loadRoster());
              },
            ),
          TextField(
            controller: _name,
            enabled: !_busy,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: l10n.groupChatName,
              hintText: l10n.groupChatNameOptional,
            ),
            onSubmitted: (_) => unawaited(_create()),
          ),
          if (_roster.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(l10n.chooseParticipants, style: context.appText.helper),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _roster.length,
                itemBuilder: (context, i) {
                  final c = _roster[i];
                  final on = _selected.contains(c.jid);
                  return CheckboxListTile(
                    dense: true,
                    value: on,
                    title: Text(
                      c.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: c.label == c.jid
                        ? null
                        : Text(
                            c.jid,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    onChanged: _busy
                        ? null
                        : (v) {
                            setState(() {
                              if (v == true) {
                                _selected.add(c.jid);
                              } else {
                                _selected.remove(c.jid);
                              }
                            });
                          },
                  );
                },
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: tg.danger, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : () => unawaited(_create()),
            child: Text(_busy ? l10n.creatingGroup : l10n.create),
          ),
        ],
      ),
    );
  }
}
