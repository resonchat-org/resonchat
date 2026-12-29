// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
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
      Color? danger(_Action action) =>
          action == _Action.ban || action == _Action.kick
          ? menu.appColors.danger
          : null;
      Widget tile(_Action action, IconData icon, String title) => ListTile(
        leading: Icon(icon, color: danger(action)),
        title: Text(title, style: TextStyle(color: danger(action))),
        onTap: () => Navigator.pop(menu, action),
      );
      return (
        general: [
          if (!blocked && !knocking && !banned)
            tile(_Action.chat, Icons.chat_bubble_outline, l10n.privateChat),
          tile(
            _Action.block,
            Icons.block,
            blocked ? l10n.unblockContact(id) : l10n.blockContact(id),
          ),
        ],
        moderation: const [],
        administration: [
          if (knocking && room.canInvite)
            tile(_Action.accept, Icons.check, l10n.accept),
          if (member.canKick)
            tile(
              _Action.kick,
              Icons.person_remove_outlined,
              knocking ? l10n.decline : l10n.removeMember,
            ),
          if (!knocking && !banned && member.canChangeUserPowerLevel)
            Builder(
              builder: (anchor) => ListTile(
                leading: const Icon(Icons.admin_panel_settings_outlined),
                title: Text(l10n.matrixPowerLevel),
                onTap: () async {
                  final labels = {
                    -1: l10n.customLevel,
                    100: l10n.makeAdmin,
                    50: l10n.roomModerator,
                    0: l10n.makeMember,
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
                    label: (n) => n < 0 ? labels[n]! : '${labels[n]} $n',
                    labelBuilder: (n) => Row(
                      children: [
                        Expanded(child: Text(labels[n]!)),
                        if (n >= 0) ...[
                          const SizedBox(width: 8),
                          Text(
                            '$n',
                            style: Theme.of(anchor).textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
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
        final result = await session.contacts.startChat(id);
        return ChatRef.tryParse(result.chatKey)?.conversationId;
      case _Action.kick:
        if (await confirm(
          knocking ? l10n.decline : l10n.removeMember,
          knocking ? id : l10n.removeMemberConfirm(id),
        )) {
          final live = room.unsafeGetUserFromMemoryOrFallback(id);
          if (live.membership == member.membership && live.canKick) {
            await live.kick();
            if (!knocking && context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(l10n.kickSucceeded)));
            }
          }
        }
      case _Action.ban:
      case _Action.unban:
        if (await confirm(
          banned ? l10n.unbanFromRoom : l10n.banFromRoom,
          banned ? id : l10n.banFromRoomConfirm(id),
        )) {
          final live = room.unsafeGetUserFromMemoryOrFallback(id);
          if (live.membership != member.membership || !live.canBan) return null;
          if (banned) {
            await live.unban();
          } else {
            await live.ban();
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(l10n.banSucceeded)));
            }
          }
        }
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
