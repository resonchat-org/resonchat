// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chats/notify_mode.dart';
import 'package:resonchat/ui_features/contacts/matrix/block_dialog.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/profile/auto_translate_sheet.dart';
import 'package:resonchat/ui_features/profile/chat_profile_sections.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';
import 'package:resonchat/ui_features/profile/profile_scaffold.dart';
import 'package:resonchat/ui_features/room/invite_member_sheet.dart';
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
    final title = room == null
        ? widget.roomId
        : session.rooms.displayName(room);
    final desktop = DesktopWindows.isTaskRoot(context);
    return ProfileScaffold(
      title: title,
      busy: busy,
      sections: [
        PageSection.list(l10n.details, Icons.info_outline, [
          if (desktop) const SizedBox(height: 12),
          if (room != null && session.client.isLogged())
            profileAvatar(
              room.isSpace
                  ? MatrixAvatar.space(session, room.avatar, radius: 48)
                  : ChatAvatar(
                      session.rooms.refFor(room.id),
                      isGroup: !room.isDirectChat,
                      title: title,
                      radius: 48,
                    ),
              publish: model.canChangeAvatar ? model.publishAvatar : null,
            ),
          if (desktop && room != null)
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          SelectableText(widget.roomId, textAlign: TextAlign.center),
          if (room != null && !room.isSpace)
            CallButton.profile(
              session.rooms.refFor(room.id),
              group: !room.isDirectChat,
            ),
        ]),
        if (room != null && !room.isSpace)
          PageSection.list(
            l10n.messages,
            Icons.chat_bubble_outline,
            _messages(room).toList(),
          ),
        if (desktop && room != null && room.directChatMatrixID == null)
          PageSection.pane(
            l10n.members,
            Icons.people_outline,
            MatrixMembers(session, room, embedded: true),
          ),
        if (room != null)
          PageSection.list(
            l10n.actions,
            Icons.more_horiz,
            _actions(room, desktop).toList(),
          ),
      ],
    );
  }

  Iterable<Widget> _messages(mx.Room room) sync* {
    final chat = session.rooms.refFor(room.id);
    final key = chat.key;
    yield ChatNotifySection(
      mode: session.conversations.notifyMode(room),
      onTap: (anchor) async {
        final mode = await pickNotifyMode(
          anchor,
          session.conversations.notifyMode(room),
        );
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

  Iterable<Widget> _actions(mx.Room room, bool desktop) sync* {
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
        yield action(
          l10n.inviteMember,
          () => showInviteMemberSheet(
            context,
            accountId: session.account.id,
            matrix: true,
            excluded: {
              session.account.userId,
              for (final user in room.getParticipants([
                mx.Membership.join,
                mx.Membership.invite,
              ]))
                user.id,
            },
            invite: (id) async {
              await model.invite(id);
              return true;
            },
          ),
        );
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
        yield OptionField<mx.JoinRules>(
          title: l10n.roomSettingsAccess,
          value: room.joinRules,
          options: rules.keys,
          label: (rule) => rules[rule]!,
          onChanged: busy
              ? null
              : (rule) => run(() async {
                  if (rule == mx.JoinRules.public &&
                      !await confirm(l10n.matrixOpenJoinConfirm)) {
                    return;
                  }
                  await model.setJoinRule(rule);
                }),
        );
      }
      if (room.canChangeJoinRules) yield DirectoryVisibility(room);
      yield RoomPermissions(room, run, busy: busy);
      if (!desktop) {
        yield action(l10n.members, () async {
          await Navigator.push<void>(
            context,
            AppPageRoute<void>(builder: (_) => MatrixMembers(session, room)),
          );
        });
      }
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
        if (mounted) DesktopWindows.finish(context, true);
      },
    );
  }

  Future<bool> confirm(String title) =>
      showConfirmationDialog(context, title: title);
}
