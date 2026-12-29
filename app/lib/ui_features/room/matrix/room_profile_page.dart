// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/notify_settings.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/layout/section_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_qr_code.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chats/notify_mode.dart';
import 'package:resonchat/ui_features/contacts/matrix/block_dialog.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';
import 'package:resonchat/ui_features/profile/auto_translate_sheet.dart';
import 'package:resonchat/ui_features/profile/chat_profile_sections.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';
import 'package:resonchat/ui_features/profile/profile_scaffold.dart';
import 'package:resonchat/ui_features/room/invite_member_sheet.dart';
import 'package:resonchat/ui_features/room/matrix/members_page.dart';
import 'package:resonchat/ui_features/room/matrix/room_config_page.dart';
import 'package:resonchat/ui_features/room/matrix/room_encryption_tile.dart';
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
    final audience = room == null ? null : matrixRoomAudience(room);
    final peer = audience?.peer;
    final group = audience?.showMembers ?? false;
    final address = room != null && room.canonicalAlias.isNotEmpty
        ? room.canonicalAlias
        : widget.roomId;
    final title = room == null
        ? widget.roomId
        : session.rooms.displayName(room);
    final desktop = DesktopWindows.isTaskRoot(context);
    return ProfileScaffold(
      title: title,
      busy: busy,
      sections: [
        PageSection.list(
          l10n.details,
          group ? Icons.groups_outlined : Icons.info_outline,
          [
            if (desktop) const SizedBox(height: 12),
            if (room != null && session.client.isLogged())
              profileAvatar(
                room.isSpace
                    ? MatrixAvatar.space(session, room.avatar, radius: 48)
                    : ChatAvatar(
                        session.rooms.refFor(room.id),
                        isGroup: peer == null,
                        title: title,
                        radius: 48,
                      ),
                publish: model.canChangeAvatar ? model.publishAvatar : null,
              ),
            if ((desktop || group) && room != null)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (group && model.canRename)
                    _editButton(l10n.editRoomName, room.name, model.rename),
                ],
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: SelectableText(
                    address,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  tooltip: l10n.copyText,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_outlined, size: 18),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: address));
                    if (mounted) {
                      ScaffoldMessenger.of(this.context)
                          .showSnackBar(SnackBar(content: Text(l10n.copied)));
                    }
                  },
                ),
              ],
            ),
            if (group && room != null) ...[
              if (room.joinRules == mx.JoinRules.public &&
                  room.canonicalAlias.isNotEmpty) ...[
                Text(l10n.roomQrJoinHint(title), textAlign: TextAlign.center),
                const SizedBox(height: 12),
                Center(child: AccountQrCode(data: matrixShareUri(address))),
              ],
              if (!room.isSpace)
                ConversationDisplayNameTile(
                  chatKey: session.rooms.refFor(room.id).key,
                  jid: room.id,
                  isRoom: true,
                  roomTitle: title,
                ),
              if (room.topic.isNotEmpty || model.canEditTopic) ...[
                ChatProfileSectionTitle(l10n.subjectHint),
                ListTile(
                  title: Text(
                    room.topic.isEmpty ? l10n.editSubject : room.topic,
                  ),
                  trailing: model.canEditTopic
                      ? _editButton(
                          l10n.editSubject,
                          room.topic,
                          model.setTopic,
                          topic: true,
                        )
                      : null,
                ),
              ],
            ],
            if (room != null && !room.isSpace)
              CallButton.profile(
                session.rooms.refFor(room.id),
                group: peer == null,
              ),
          ],
        ),
        if (room != null && !room.isSpace)
          PageSection.list(l10n.messages, Icons.chat_bubble_outline, [
            if (!desktop) ChatProfileSectionTitle(l10n.messages),
            ..._messages(room),
          ]),
        if (desktop && room != null && group)
          PageSection.pane(
            l10n.members,
            Icons.people_outline,
            MatrixMembers(session, room, embedded: true),
          ),
        if (!desktop && room != null && group)
          PageSection.list(l10n.members, Icons.people_outline, [
            ListTile(
              leading: const Icon(Icons.people_outline),
              title: Text(l10n.members),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push<void>(
                context,
                AppPageRoute<void>(
                  builder: (_) => MatrixMembers(session, room),
                ),
              ),
            ),
          ]),
        if (room != null)
          PageSection.list(
            l10n.actions,
            Icons.more_horiz,
            _actions(room, desktop, audience!).toList(),
          ),
      ],
    );
  }

  Widget _editButton(
    String label,
    String initial,
    Future<void> Function(String) save, {
    bool topic = false,
  }) => IconButton(
    tooltip: label,
    visualDensity: VisualDensity.compact,
    icon: const Icon(Icons.edit_outlined, size: 18),
    onPressed: busy
        ? null
        : () => run(() async {
            final value = await showTextInputDialog(
              context,
              label,
              initialValue: initial,
              submit: l10n.save,
              maxLines: topic ? 4 : 1,
            );
            if (mounted &&
                value != null &&
                value != initial &&
                (topic || value.isNotEmpty)) {
              await save(value);
            }
          }),
  );

  Iterable<Widget> _messages(mx.Room room) sync* {
    final chat = session.rooms.refFor(room.id);
    final key = chat.key;
    yield MatrixRoomEncryptionTile(model, run, busy: busy);
    yield ChatNotifySection(
      mode: session.conversations.notifyMode(room),
      onTap: (anchor) async {
        final settings = MatrixNotifySettings(room);
        final selection = await pickNotifySettings(
          anchor,
          session.conversations.notifyMode(room),
          except: settings.except,
          loadPeople: matrixDisplayPeer(room) != null
              ? null
              : () async {
                  final members = await room.requestParticipants(
                    const [mx.Membership.join],
                    true,
                    true,
                  );
                  return [
                    for (final member in members)
                      if (member.id != room.client.userID)
                        (
                          key: member.id,
                          nick: member.calcDisplayname(),
                          address: member.id,
                        ),
                  ];
                },
        );
        if (selection != null && mounted) {
          await run(
            () => settings.save(selection.mode, except: selection.except),
          );
        }
      },
    );
    yield ChatAutoTranslateSection(chatKey: key);
    yield ChatAppearanceSection(chatJid: key);
  }

  Iterable<Widget> _actions(
    mx.Room room,
    bool desktop,
    MatrixRoomAudience audience,
  ) sync* {
    if (!desktop) yield ChatProfileSectionTitle(l10n.actions);
    if (audience.peer case final id?) {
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
    } else if (audience.showMembers) {
      final invite = matrixRoomInvite(session, room);
      if (invite != null) {
        yield ListTile(
          leading: const Icon(Icons.person_add_outlined),
          title: Text(l10n.inviteMember),
          onTap: busy ? null : () => run(() => invite(context)),
        );
      }
      yield ListTile(
        leading: const Icon(Icons.tune),
        title: Text(l10n.roomSettings),
        trailing: const Icon(Icons.chevron_right),
        onTap: busy
            ? null
            : () {
                AppNavigator.of(context).openTaskForResult<void>(
                  DesktopTask.roomConfig,
                  (_) => MatrixRoomConfigPage(model),
                );
              },
      );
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
