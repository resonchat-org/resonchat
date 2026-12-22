// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';

/// Conversations “Create public channel”.
Future<void> showCreatePublicChannelSheet(
  BuildContext context, {
  String? accountId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CreatePublicChannelSheet(initialAccountId: accountId),
  );
}

class _CreatePublicChannelSheet extends ConsumerStatefulWidget {
  const _CreatePublicChannelSheet({this.initialAccountId});

  final String? initialAccountId;

  @override
  ConsumerState<_CreatePublicChannelSheet> createState() =>
      _CreatePublicChannelSheetState();
}

class _CreatePublicChannelSheetState
    extends ConsumerState<_CreatePublicChannelSheet> {
  final _name = TextEditingController();
  final _jid = TextEditingController();
  bool _busy = false;
  String? _error;
  var _jidTouched = false;
  String? _accountId;

  @override
  void initState() {
    super.initState();
    _accountId = defaultActionAccountId(
      protocol: ProtocolId.xmpp,
      preferred: widget.initialAccountId,
    );
    _jid.addListener(() => setState(() {}));
    unawaited(_suggestJid());
  }

  @override
  void dispose() {
    _name.dispose();
    _jid.dispose();
    super.dispose();
  }

  Future<void> _suggestJid() async {
    final id = _accountId;
    if (id == null) return;
    final address = await ref.read(roomSetupProvider).suggestAddress(id);
    if (!mounted || _accountId != id || _jidTouched || address == null) return;
    _jid.text = address;
  }

  Future<void> _create() async {
    final l10n = context.l10n;
    final address = completeJidCandidate(_jid.text);
    if (address == null) {
      setState(() => _error = l10n.invalidRoomAddress);
      return;
    }
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(roomSetupProvider)
          .create(_accountId, _name.text.trim(), channelAddress: address);
      if (!mounted) return;
      if (result.chat case final chat?) {
        Navigator.of(context).pop();
        openChat(context, chat.key);
        return;
      }
      _error = describeCreateError(l10n, result.error);
    } catch (_) {
      _error = l10n.createRoomFailed;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.createPublicChannel,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          AccountActionPicker(
            accounts: accountsReadyForActions(protocol: ProtocolId.xmpp),
            selectedId: _accountId,
            enabled: !_busy,
            onChanged: (id) {
              setState(() {
                _accountId = id;
                _jidTouched = false;
                _jid.clear();
              });
              unawaited(_suggestJid());
            },
          ),
          TextField(
            controller: _name,
            enabled: !_busy,
            decoration: InputDecoration(labelText: l10n.channelName),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _jid,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: l10n.channelAddress,
              hintText: l10n.roomAddressHint,
              errorText:
                  _jid.text.trim().isNotEmpty &&
                      completeJidCandidate(_jid.text) == null
                  ? l10n.invalidJid
                  : null,
            ),
            onChanged: (_) => _jidTouched = true,
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: tg.danger, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy || completeJidCandidate(_jid.text) == null
                ? null
                : () => unawaited(_create()),
            child: Text(_busy ? l10n.creatingRoom : l10n.create),
          ),
        ],
      ),
    );
  }
}
