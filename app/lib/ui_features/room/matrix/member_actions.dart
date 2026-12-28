// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_features/contacts/matrix/block_dialog.dart';
import 'package:resonchat/ui_features/room/matrix/permissions.dart';
import 'package:resonchat/ui_features/room/member_menu.dart';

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

  int? level;
  final action = await showMemberMenu<_Action>(
    context,
    name: member.calcDisplayname(),
    address: id,
    actions: (menu) {
      Widget tile(_Action action, IconData icon, String title) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        onTap: () => Navigator.pop(menu, action),
      );
      return (
        general: [
          tile(
            _Action.block,
            Icons.block,
            blocked ? l10n.unblockContact(id) : l10n.blockContact(id),
          ),
          if (!blocked && !knocking && !banned)
            tile(_Action.chat, Icons.chat_outlined, l10n.sendMessage),
        ],
        moderation: [
          if (knocking && room.canInvite)
            tile(_Action.accept, Icons.check, l10n.accept),
          if (member.canKick)
            tile(
              _Action.kick,
              Icons.person_remove_outlined,
              knocking ? l10n.decline : l10n.removeMember,
            ),
        ],
        administration: [
          if (!knocking && !banned && member.canChangeUserPowerLevel)
            Builder(
              builder: (anchor) => ListTile(
                leading: const Icon(Icons.admin_panel_settings_outlined),
                title: Text(l10n.matrixPowerLevel),
                onTap: () async {
                  final labels = {
                    -1: l10n.customLevel,
                    100: '100 · ${l10n.makeAdmin}',
                    50: '50 · ${l10n.roomModerator}',
                    0: '0 · ${l10n.makeMember}',
                  };
                  final selected = await pickOption(
                    anchor,
                    title: l10n.matrixPowerLevel,
                    options: labels.keys.where(
                      (n) =>
                          n == -1 ||
                          n <= room.ownPowerLevel.level &&
                              n != member.powerLevel.level,
                    ),
                    label: (n) => labels[n]!,
                  );
                  if (selected != null && menu.mounted) {
                    level = selected;
                    Navigator.pop(menu, _Action.power);
                  }
                },
              ),
            ),
          if (member.canBan)
            banned
                ? tile(_Action.unban, Icons.lock_open, l10n.unbanFromRoom)
                : tile(_Action.ban, Icons.block, l10n.banFromRoom),
        ],
      );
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
        if (level == -1) {
          level = await editMatrixPowerLevel(
            context,
            l10n.matrixPowerLevel,
            current: member.powerLevel.level,
            limit: limit,
            member: true,
          );
        }
        final chosen = level;
        if (chosen != null &&
            context.mounted &&
            await confirm(l10n.matrixPowerLevel, '$id → $chosen')) {
          final live = room.unsafeGetUserFromMemoryOrFallback(id);
          if (live.canChangeUserPowerLevel &&
              chosen <= room.ownPowerLevel.level &&
              live.powerLevel.level != chosen) {
            await room.setPower(id, chosen);
          }
        }
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            describeRoomError(l10n, error, l10n.matrixActionFailed),
          ),
        ),
      );
    }
  }
  return null;
}
