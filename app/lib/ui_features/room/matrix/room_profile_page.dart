// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chats/matrix/notify_mode_sheet.dart';
import 'package:resonchat/ui_features/contacts/matrix/block_dialog.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/profile/auto_translate_sheet.dart';
import 'package:resonchat/ui_features/profile/chat_profile_sections.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';
import 'package:resonchat/ui_features/room/matrix/members_page.dart';
import 'package:resonchat/ui_features/room/matrix/permissions.dart';
import 'package:resonchat/ui_features/room/matrix/room_profile_viewmodel.dart';
import 'package:resonchat/ui_features/security/matrix/verification_page.dart';

class MatrixRoomProfilePage extends ConsumerStatefulWidget {
  const MatrixRoomProfilePage(this.session, {super.key, required this.roomId});
  final MatrixSession session;
  final String roomId;
  @override
  ConsumerState<MatrixRoomProfilePage> createState() =>
      _MatrixRoomProfilePageState();
}

class _MatrixRoomProfilePageState extends ConsumerState<MatrixRoomProfilePage>
    with MatrixProfileActions<MatrixRoomProfilePage> {
  @override
  MatrixSession get session => widget.session;

  late final model = MatrixRoomProfileViewModel(session, widget.roomId);
  @override
  Widget build(BuildContext context) {
    final room = model.room;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          room == null ? widget.roomId : session.rooms.displayName(room),
        ),
      ),
      body: ListView(
        children: [
          if (busy) const LinearProgressIndicator(),
          if (room != null && session.client.isLogged())
            profileAvatar(
              room.avatar,
              group: !room.isDirectChat,
              publish: model.canChangeAvatar ? model.publishAvatar : null,
            ),
          SelectableText(widget.roomId, textAlign: TextAlign.center),
          if (room != null) ..._room(room),
        ],
      ),
    );
  }

  Iterable<Widget> _room(mx.Room room) sync* {
    if (!room.isSpace) {
      final chat = session.rooms.refFor(room.id);
      final key = chat.key;
      yield CallButton.profile(chat, group: !room.isDirectChat);
      yield ChatNotifySection(
        mode: session.conversations.notifyMode(room),
        onTap: () async {
          final mode = await pickMatrixNotifyMode(context);
          if (mode != null && mounted) {
            await run(() => session.conversations.setNotifyMode(room.id, mode));
          }
        },
      );
      yield ChatAutoTranslateSection(chatKey: key);
      yield ChatAppearanceSection(chatJid: key);
      yield ListTile(
        title: Text(
          room.encrypted ? l10n.matrixEncrypted : l10n.matrixUnencrypted,
        ),
        subtitle: Text(room.topic),
      );
      if (model.canEnableEncryption) {
        yield action(l10n.matrixEnableEncryption, () async {
          if (await confirm(l10n.matrixEnableEncryption)) {
            await model.enableEncryption();
          }
        });
      }
    }
    if (room.directChatMatrixID case final id?) {
      if (id != session.account.userId) {
        yield action(
          session.blocks.contains(id)
              ? l10n.unblockContact(id)
              : l10n.blockContact(id),
          () => changeMatrixBlock(context, session, id),
        );
      }
      if (!session.blocks.contains(id)) {
        yield action(l10n.verifyIdentity, () async {
          final request = await model.verify(id);
          if (mounted) await showMatrixVerification(context, session, request);
        });
      }
    } else {
      if (room.canInvite) {
        yield prompt(l10n.inviteMember, model.invite, hint: l10n.matrixIdHint);
      }
      if (model.canRename) {
        yield prompt(l10n.editRoomName, model.rename, hint: room.name);
      }
      if (model.canEditTopic) {
        yield prompt(l10n.editSubject, model.setTopic, hint: room.topic);
      }
      final rules = {
        mx.JoinRules.invite: l10n.matrixInviteOnly,
        mx.JoinRules.knock: l10n.joinByRequest,
        mx.JoinRules.public: l10n.publicJoin,
      };
      if (room.canChangeJoinRules && rules.containsKey(room.joinRules)) {
        yield ListTile(
          title: Text(l10n.roomSettingsAccess),
          trailing: DropdownButton<mx.JoinRules>(
            value: room.joinRules,
            items: [
              for (final rule in rules.entries)
                DropdownMenuItem(value: rule.key, child: Text(rule.value)),
            ],
            onChanged: busy
                ? null
                : (rule) => run(() async {
                    if (rule == null || rule == room.joinRules) return;
                    if (rule == mx.JoinRules.public &&
                        !await confirm(l10n.matrixOpenJoinConfirm)) {
                      return;
                    }
                    await model.setJoinRule(rule);
                  }),
          ),
        );
      }
      if (room.canChangeJoinRules) yield DirectoryVisibility(room);
      yield RoomPermissions(room, run, busy: busy);
      yield action(l10n.members, () async {
        await Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => MatrixMembers(session, room)),
        );
      });
    }
    yield action(
      room.isSpace ? l10n.matrixLeaveSpace : l10n.leaveRoom,
      () async {
        if (!await confirm(
          room.isSpace ? l10n.matrixLeaveSpace : l10n.matrixLeaveConfirm,
        )) {
          return;
        }
        await model.leave();
        if (mounted) Navigator.pop(context, true);
      },
    );
  }

  Future<bool> confirm(String title) =>
      showConfirmationDialog(context, title: title);
}
