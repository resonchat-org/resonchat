// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/room/matrix/join_request.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';

/// Asks for a room JID and a nickname, then joins.
/// Shows the join-room sheet, optionally prefilled from an `xmpp:?join` URI.
Future<void> showJoinRoomSheet(
  BuildContext context, {
  String? initialRoomJid,
  String? accountId,
}) async {
  final key = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (_) => JoinRoomSheet(
      initialRoomJid: initialRoomJid,
      initialAccountId: accountId,
    ),
  );
  if (context.mounted && key != null) openChat(context, key);
}

class JoinRoomSheet extends ConsumerStatefulWidget {
  const JoinRoomSheet({super.key, this.initialRoomJid, this.initialAccountId});

  /// Bare room JID from an `xmpp:room@muc.example?join` link.
  final String? initialRoomJid;

  /// Prefill when the contacts filter already selected an account.
  final String? initialAccountId;

  @override
  ConsumerState<JoinRoomSheet> createState() => _JoinRoomSheetState();
}

class _JoinRoomSheetState extends ConsumerState<JoinRoomSheet> {
  final _room = TextEditingController();
  final _nick = TextEditingController();
  String? _accountId;
  String? _error;
  bool _busy = false;

  ProtocolId? get _prefillProtocol {
    final value = widget.initialRoomJid?.trim();
    if (value == null || value.isEmpty) return null;
    return isMatrixRoomAddress(value) ? ProtocolId.matrix : ProtocolId.xmpp;
  }

  bool get _matrix =>
      _accountId != null &&
      accountHub.session(_accountId!)?.account.protocol == ProtocolId.matrix;

  String? get _address {
    final value = _room.text.trim();
    if (!_matrix) return completeJidCandidate(value);
    return isMatrixRoomAddress(value) ? value : null;
  }

  @override
  void initState() {
    super.initState();
    _accountId = defaultActionAccountId(
      protocol: _prefillProtocol,
      preferred: widget.initialAccountId,
    );
    _applyNickFromAccount();
    final prefill = widget.initialRoomJid?.trim();
    if (prefill != null && prefill.isNotEmpty) {
      _room.text = prefill;
    }
    _room.addListener(() => setState(() {}));
    _nick.addListener(() => setState(() {}));
  }

  void _applyNickFromAccount() {
    final id = _accountId;
    final session = id == null ? null : accountHub.xmppSession(id);
    final bare = session?.account.userId ?? '';
    final local = bare.contains('@') ? bare.split('@').first : bare;
    if (local.isNotEmpty) _nick.text = local;
  }

  @override
  void dispose() {
    _room.dispose();
    _nick.dispose();
    super.dispose();
  }

  Future<void> _join({bool knock = false}) async {
    if (_busy) return;
    final roomJid = _address;
    final nick = _nick.text.trim();
    final l10n = context.l10n;
    final matrix = _matrix;
    final id = _accountId;
    if (id == null) {
      setState(() => _error = l10n.noAccountReady);
      return;
    }
    if (roomJid == null || (!matrix && nick.isEmpty)) {
      setState(
        () =>
            _error = matrix ? l10n.matrixInvalidAddress : l10n.joinRoomNeedBoth,
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (knock) {
        final session = accountHub.session(id);
        if (session is MatrixSession &&
            await requestMatrixJoin(context, session, roomJid) &&
            mounted) {
          Navigator.pop(context);
        }
        return;
      }
      final result = await ref.read(roomSetupProvider).join(id, roomJid, nick);
      if (!mounted) return;
      if (result.key case final key?) {
        Navigator.pop(context, key);
      } else if (result.error case final failure?) {
        _error = _describe(l10n, failure);
      } else {
        _error = matrix ? l10n.matrixInvalidAddress : l10n.noAccountReady;
      }
    } catch (e) {
      _error = matrix ? l10n.matrixActionFailed : _describe(l10n, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// One sentence per refusal.
  ///
  /// Matched on the error *type* rather than on its text: moxxmpp's own
  /// `toString()` is not a contract, and a message that has to be rewritten
  /// every time it changes is a message that will be wrong for one release.
  static String _describe(AppLocalizations l10n, Object error) {
    if (error is NicknameTakenError) return l10n.nicknameTaken;
    if (error is PasswordRequiredError) return l10n.roomNeedsPassword;
    if (error is BannedFromRoomError) return l10n.bannedFromRoom;
    if (error is RoomFullError) return l10n.roomFull;
    if (error is JoinForbiddenError) return l10n.joinForbidden;
    if (error is NoNicknameSpecified) return l10n.nicknameRequired;
    if (error is RoomNotFoundError) return l10n.roomNotFound;
    if (error is MucServiceUnresponsive) return l10n.mucUnresponsive;
    return l10n.joinRoomFailed('$error');
  }

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.joinRoom, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          AccountActionPicker(
            accounts: accountsReadyForActions(protocol: _prefillProtocol),
            selectedId: _accountId,
            enabled: !_busy,
            onChanged: (id) {
              setState(() {
                _accountId = id;
                _error = null;
                _applyNickFromAccount();
              });
            },
          ),
          TextField(
            controller: _room,
            enabled: !_busy,
            autofocus: true,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: l10n.roomAddress,
              hintText: _matrix ? '#room:example.org' : l10n.roomAddressHint,
              errorText: _room.text.trim().isNotEmpty && _address == null
                  ? (_matrix ? l10n.matrixInvalidAddress : l10n.invalidJid)
                  : null,
            ),
          ),
          if (!_matrix) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _nick,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: l10n.yourNicknameInRoom,
                helperText: l10n.nicknameHelper,
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: tg.danger, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed:
                _busy ||
                    _address == null ||
                    (!_matrix && _nick.text.trim().isEmpty)
                ? null
                : _join,
            child: Text(_busy ? l10n.joining : l10n.join),
          ),
          if (_matrix)
            TextButton(
              onPressed: _busy || _address == null
                  ? null
                  : () => _join(knock: true),
              child: Text(l10n.requestJoin),
            ),
        ],
      ),
    );
  }
}
