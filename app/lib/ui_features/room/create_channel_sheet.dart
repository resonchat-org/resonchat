// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';

Future<ChatRef?> showCreatePublicChannelSheet(
  BuildContext context, {
  String? accountId,
}) => showAdaptiveForm<ChatRef>(
  context: context,
  builder: (_) => _CreatePublicChannelSheet(initialAccountId: accountId),
);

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
  final _address = TextEditingController();
  bool _busy = false;
  String? _error;
  int _addressRevision = 0;
  String? _accountId;

  @override
  void initState() {
    super.initState();
    _accountId = defaultActionAccountId(preferred: widget.initialAccountId);
    _name.addListener(_edited);
    _address.addListener(_edited);
    unawaited(_suggestAddress());
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  void _edited() => setState(() => _error = null);

  Future<void> _suggestAddress() async {
    final id = _accountId;
    if (id == null) return;
    final revision = ++_addressRevision;
    try {
      final address = await ref.read(roomSetupProvider).suggestAddress(id);
      if (mounted && revision == _addressRevision && address != null) {
        _address.text = address;
      }
    } on Exception {
      // Service discovery is optional. Manual addresses still work.
    }
  }

  Future<void> _create(String address) async {
    final l10n = context.l10n;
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
        Navigator.pop(context, chat);
        return;
      }
      _error = describeCreateError(l10n, result.error);
    } catch (error) {
      _error = describeCreateError(l10n, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final server = ref.watch(roomSetupProvider).aliasServer(_accountId);
    final address = server == null
        ? completeJidCandidate(_address.text)
        : localRoomAlias(_address.text, server);
    return AdaptiveDialog(
      scrollable: true,
      title: Text(l10n.createPublicChannel),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AccountActionPicker(
            selectedId: _accountId,
            enabled: !_busy,
            onChanged: (id) {
              setState(() {
                _accountId = id;
                _error = null;
                _address.clear();
              });
              unawaited(_suggestAddress());
            },
          ),
          Text(l10n.publicChannelNotice),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: l10n.channelName,
              hintText: l10n.optional,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _address,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: l10n.channelAddress,
              hintText: server == null
                  ? l10n.roomAddressHint
                  : '#channel:$server',
              helperText: server != null && address != _address.text.trim()
                  ? address
                  : null,
              helperMaxLines: 2,
              errorMaxLines: 3,
              errorText: _address.text.trim().isNotEmpty && address == null
                  ? (server == null ? l10n.invalidJid : l10n.invalidRoomAddress)
                  : null,
            ),
            onChanged: (_) => _addressRevision++,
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
            onPressed: _busy || address == null
                ? null
                : () => unawaited(_create(address)),
            child: Text(_busy ? l10n.creatingRoom : l10n.create),
          ),
        ],
      ),
    );
  }
}
