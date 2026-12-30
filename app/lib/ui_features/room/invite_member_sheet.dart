// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_features/room/invitee_picker.dart';

typedef RoomInvite = Future<void> Function(BuildContext);

RoomInvite? matrixRoomInvite(MatrixSession session, mx.Room room) {
  if (!room.canInvite || room.isExtinct) return null;
  return (context) => showInviteMemberSheet(
    context,
    accountId: session.account.id,
    matrix: true,
    excluded: {
      session.account.userId,
      for (final user in room.getParticipants(const [
        mx.Membership.join,
        mx.Membership.invite,
      ]))
        user.id,
    },
    invite: (id) async {
      if (!room.canInvite || room.isExtinct) return false;
      await room.invite(mx.UserId(id));
      return true;
    },
  );
}

RoomInvite? xmppRoomInvite(String chatKey, GroupChat room) {
  if (room.capabilities?.canInvite != true) return null;
  return (context) {
    final (:session, jid: bare) = resolveChatKey(chatKey);
    return showInviteMemberSheet(
      context,
      accountId: session.account.id,
      matrix: false,
      excluded: {
        session.account.userId,
        bare,
        for (final occupant in room.occupants)
          if (occupant.realJid case final id?) id.split('/').first,
      },
      invite: (id) => session.xmpp.inviteToRoom(bare, id),
    );
  };
}

Future<void> showInviteMemberSheet(
  BuildContext context, {
  required String accountId,
  required bool matrix,
  required Set<String> excluded,
  required Future<bool> Function(String) invite,
}) async {
  final l = context.l10n;
  List<String>? selected;
  var busy = false;
  InviteFailure? failure;
  final ok = await showAdaptiveForm<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final targets = selected;
        return AdaptiveDialog(
          title: Text(l.inviteMember),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InviteePicker(
                accountId: accountId,
                matrix: matrix,
                excluded: excluded,
                enabled: !busy,
                onChanged: (value) => update(() => selected = value),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: busy || targets == null || targets.isEmpty
                    ? null
                    : () async {
                        update(() => busy = true);
                        failure = await inviteRoomMembers(targets, invite);
                        if (ctx.mounted) Navigator.pop(ctx, failure == null);
                      },
                child: Text(l.inviteMember),
              ),
            ],
          ),
        );
      },
    ),
  );
  if (!context.mounted || ok == null) return;
  if (ok) {
    AppNotice.of(context).success(l.inviteSent);
  } else {
    AppNotice.of(context).error(describeInviteFailure(l, failure!));
  }
}
