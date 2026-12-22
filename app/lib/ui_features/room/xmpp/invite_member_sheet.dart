// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Invite into an existing room: pick roster contacts (same list as creating
// a private group) and/or type a bare JID. Bottom sheet, not a dialog.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/xmpp/rooms.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/room/invitee_picker.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';

/// `true` when every invite was accepted by the server, `false` when any
/// failed, `null` when the sheet was dismissed.
Future<bool?> showInviteMemberSheet(
  BuildContext context, {
  required String chatJid,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _InviteMemberSheet(chatJid: chatJid),
  );
}

class _InviteMemberSheet extends ConsumerStatefulWidget {
  const _InviteMemberSheet({required this.chatJid});

  final String chatJid;

  @override
  ConsumerState<_InviteMemberSheet> createState() => _InviteMemberSheetState();
}

class _InviteMemberSheetState extends ConsumerState<_InviteMemberSheet> {
  final _jid = TextEditingController();
  var _selected = <String>{};
  List<Invitee> _roster = const [];
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRoster());
  }

  @override
  void dispose() {
    _jid.dispose();
    super.dispose();
  }

  Future<void> _loadRoster() async {
    final resolved = resolveChatKey(widget.chatJid);
    final rows = await ref
        .read(roomSetupProvider)
        .invitees(resolved.session.account.id);
    if (!mounted) return;
    final mine = resolved.session.account.userId.toLowerCase();
    final room = resolved.jid.toLowerCase();
    final present = <String>{
      for (final o
          in ref.read(roomStateProvider(widget.chatJid)).value?.occupants ??
              const [])
        if (o.realJid != null && o.realJid!.trim().isNotEmpty)
          o.realJid!.trim().toLowerCase(),
    };
    setState(() {
      _roster = [
        for (final r in rows)
          if (r.jid.toLowerCase() != mine &&
              r.jid.toLowerCase() != room &&
              !present.contains(r.jid.toLowerCase()))
            r,
      ];
    });
  }

  Future<void> _send() async {
    if (_busy) return;
    final l10n = context.l10n;
    final typed = _jid.text.trim();
    final targets = {..._selected};
    if (typed.isNotEmpty) {
      final jid = completeJidCandidate(typed);
      if (jid == null) {
        setState(() => _error = l10n.invalidJid);
        return;
      }
      targets.add(jid);
    }
    if (targets.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final (:session, jid: roomJid) = resolveChatKey(widget.chatJid);
    var ok = true;
    for (final jid in targets) {
      try {
        if (!await session.xmpp.inviteToRoom(roomJid, jid)) ok = false;
      } catch (_) {
        ok = false;
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop(ok);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final typed = _jid.text.trim();
    final typedJid = typed.isEmpty ? null : completeJidCandidate(typed);
    final typedOk = typed.isEmpty || typedJid != null;
    final canSend =
        !_busy && typedOk && (_selected.isNotEmpty || typedJid != null);
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.inviteMember,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _jid,
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  hintText: l10n.jidHint,
                  errorText: typed.isNotEmpty && typedJid == null
                      ? l10n.invalidJid
                      : null,
                ),
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) {
                  if (canSend) unawaited(_send());
                },
              ),
              InviteePicker(
                roster: _roster,
                selected: _selected,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _selected = value),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: tg.danger, fontSize: 13)),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: canSend ? () => unawaited(_send()) : null,
                child: Text(l10n.inviteMember),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
