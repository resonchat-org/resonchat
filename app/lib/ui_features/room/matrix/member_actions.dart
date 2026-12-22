// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/contacts/matrix/block_dialog.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';
import 'package:resonchat/ui_features/room/member_sheet.dart';

enum _Action { block, accept, chat, kick, ban, unban, power }

Future<String?> matrixMemberActions(
  BuildContext context,
  MatrixSession session,
  mx.User member,
) async {
  final room = member.room;
  final id = member.id;
  if (id == room.client.userID) return null;
  final l10n = context.l10n;
  final blocked = session.blocks.contains(id);
  final knocking = member.membership == mx.Membership.knock;
  final banned = member.membership == mx.Membership.ban;

  final action = await showMemberSheet<_Action>(
    context,
    name: member.calcDisplayname(),
    address: id,
    actions: (sheet) {
      Widget tile(_Action action, IconData icon, String title) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        onTap: () => Navigator.pop(sheet, action),
      );
      return [
        tile(
          _Action.block,
          Icons.block,
          blocked ? l10n.unblockContact(id) : l10n.blockContact(id),
        ),
        if (knocking && room.canInvite)
          tile(_Action.accept, Icons.check, l10n.accept),
        if (!blocked && !knocking && !banned)
          tile(_Action.chat, Icons.chat_outlined, l10n.sendMessage),
        if (!knocking && !banned && member.canChangeUserPowerLevel)
          tile(
            _Action.power,
            Icons.admin_panel_settings_outlined,
            l10n.matrixPowerLevel,
          ),
        if (member.canKick)
          tile(
            _Action.kick,
            Icons.person_remove_outlined,
            knocking ? l10n.decline : l10n.removeMember,
          ),
        if (member.canBan)
          banned
              ? tile(_Action.unban, Icons.lock_open, l10n.unbanFromRoom)
              : tile(_Action.ban, Icons.block, l10n.banFromRoom),
      ];
    },
  );
  if (!context.mounted || action == null) return null;
  Future<bool> confirm(String title, String body) => confirmMemberAction(
    context,
    title: title,
    body: body,
    actionLabel: title,
  );
  try {
    switch (action) {
      case _Action.block:
        await changeMatrixBlock(context, session, id);
      case _Action.accept:
        if (room.unsafeGetUserFromMemoryOrFallback(id).membership ==
                mx.Membership.knock &&
            room.canInvite) {
          await room.invite(id);
        }
      case _Action.chat:
        return await room.client.startDirectChat(id, enableEncryption: true);
      case _Action.kick:
        if (await confirm(
          knocking ? l10n.decline : l10n.removeMember,
          knocking ? id : l10n.removeMemberConfirm(id),
        )) {
          final live = room.unsafeGetUserFromMemoryOrFallback(id);
          if (live.membership == member.membership && live.canKick) {
            await live.kick();
          }
        }
      case _Action.ban:
        if (await confirm(l10n.banFromRoom, l10n.banFromRoomConfirm(id))) {
          await member.ban();
        }
      case _Action.unban:
        if (await confirm(l10n.unbanFromRoom, id)) await member.unban();
      case _Action.power:
        final limit = room.ownPowerLevel.level;
        var level = await showDialog<int>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: Text(l10n.matrixPowerLevel),
            children: [
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, -1),
                child: Text(l10n.customLevel),
              ),
              for (final n in [100, 50, 0])
                if (n <= limit && n != member.powerLevel.level)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, n),
                    child: Text(
                      '$n · ${n == 100
                          ? l10n.makeAdmin
                          : n == 50
                          ? l10n.roomModerator
                          : l10n.makeMember}',
                    ),
                  ),
            ],
          ),
        );
        if (level == -1 && context.mounted) {
          final text = await showTextInputDialog(
            context,
            l10n.matrixPowerLevel,
            description: l10n.matrixLevelHint,
            hint: '0 – $limit',
          );
          if (text == null) return null;
          level = int.parse(text);
          if (level < 0 || level > limit) throw const FormatException();
        }
        if (level != null &&
            context.mounted &&
            await confirm(l10n.matrixPowerLevel, '$id → $level')) {
          await room.setPower(id, level);
        }
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.matrixActionFailed)));
    }
  }
  return null;
}
