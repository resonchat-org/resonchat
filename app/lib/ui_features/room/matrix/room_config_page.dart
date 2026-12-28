// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';
import 'package:resonchat/ui_features/room/matrix/permissions.dart';
import 'package:resonchat/ui_features/room/matrix/room_encryption_tile.dart';
import 'package:resonchat/ui_features/room/matrix/room_profile_viewmodel.dart';

class MatrixRoomConfigPage extends ConsumerStatefulWidget {
  const MatrixRoomConfigPage(this.model, {super.key});
  final MatrixRoomProfileViewModel model;

  @override
  ConsumerState<MatrixRoomConfigPage> createState() =>
      _MatrixRoomConfigPageState();
}

class _MatrixRoomConfigPageState extends ConsumerState<MatrixRoomConfigPage>
    with MatrixProfileActions<MatrixRoomConfigPage> {
  MatrixRoomProfileViewModel get model => widget.model;
  @override
  MatrixSession get session => model.session;

  Future<void> _editAlias() async {
    final server = session.rooms.aliasServer;
    final alias = model.room!.canonicalAlias;
    final value = await showTextInputDialog(
      context,
      l10n.matrixRoomAlias,
      description: l10n.matrixAliasHint,
      initialValue: alias.domain == server ? alias : null,
      hint: '#channel:$server',
      submit: l10n.save,
      validator: (text) =>
          model.parseAlias(text ?? '') == null ? l10n.invalidRoomAddress : null,
    );
    if (mounted && value != null) await run(() => model.setAlias(value));
  }

  @override
  Widget build(BuildContext context) {
    final room = model.room;
    final rules = {
      mx.JoinRules.invite: l10n.matrixInviteOnly,
      mx.JoinRules.knock: l10n.joinByRequest,
      mx.JoinRules.public: l10n.publicJoin,
    };
    final history = {
      mx.HistoryVisibility.joined: l10n.matrixHistoryJoined,
      mx.HistoryVisibility.invited: l10n.matrixHistoryInvited,
      mx.HistoryVisibility.shared: l10n.matrixHistoryShared,
      if (model.canPublishHistory ||
          room?.historyVisibility == mx.HistoryVisibility.worldReadable)
        mx.HistoryVisibility.worldReadable: l10n.matrixHistoryPublic,
    };
    return Scaffold(
      appBar: AppBar(title: Text(l10n.roomSettings)),
      body: ExpressiveBackdrop(
        standalone: true,
        child: room == null
            ? Center(child: Text(l10n.roomUnavailable))
            : ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  if (busy) const LinearProgressIndicator(),
                  if (!room.isSpace) ...[
                    ExpressiveSectionLabel(l10n.security),
                    ExpressiveGroup(
                      children: [
                        MatrixRoomEncryptionTile(model, run, busy: busy),
                      ],
                    ),
                  ],
                  ExpressiveSectionLabel(l10n.roomSettingsInfo),
                  ExpressiveGroup(
                    children: [
                      ListTile(
                        title: Text(l10n.matrixRoomId),
                        subtitle: SelectableText(room.id),
                      ),
                      if (room.roomVersion case final version?)
                        ListTile(
                          title: Text(l10n.matrixRoomVersion),
                          trailing: Text(version),
                          subtitle: Text(
                            room.isFederated
                                ? l10n.matrixFederated
                                : l10n.matrixLocalOnly,
                          ),
                        ),
                      if (model.canEditAlias || room.canonicalAlias.isNotEmpty)
                        ListTile(
                          title: Text(l10n.matrixRoomAlias),
                          subtitle: room.canonicalAlias.isEmpty
                              ? null
                              : Text(room.canonicalAlias),
                          trailing: model.canEditAlias
                              ? const Icon(Icons.edit_outlined)
                              : null,
                          onTap: busy || !model.canEditAlias
                              ? null
                              : _editAlias,
                        ),
                    ],
                  ),
                  ExpressiveSectionLabel(l10n.roomSettingsAccess),
                  ExpressiveGroup(
                    children: [
                      if (rules.containsKey(
                        room.joinRules ?? mx.JoinRules.invite,
                      ))
                        OptionField<mx.JoinRules>(
                          title: l10n.matrixJoining,
                          value: room.joinRules ?? mx.JoinRules.invite,
                          options: rules.keys,
                          label: (rule) => rules[rule]!,
                          onChanged: busy || !room.canChangeJoinRules
                              ? null
                              : (rule) async {
                                  if (rule == mx.JoinRules.public &&
                                      !await showConfirmationDialog(
                                        context,
                                        title: l10n.matrixOpenJoinConfirm,
                                        body: room.encrypted
                                            ? l10n.matrixEncryptedJoinWarning
                                            : null,
                                      )) {
                                    return;
                                  }
                                  if (mounted) {
                                    await run(() => model.setJoinRule(rule));
                                  }
                                },
                        )
                      else
                        ListTile(
                          title: Text(l10n.matrixJoining),
                          subtitle: Text(
                            room.joinRules == mx.JoinRules.private
                                ? l10n.matrixInviteOnly
                                : l10n.matrixRestrictedJoin,
                          ),
                        ),
                      if (room.canChangeJoinRules) DirectoryVisibility(room),
                      SwitchListTile(
                        title: Text(l10n.matrixGuests),
                        value: room.guestAccess == mx.GuestAccess.canJoin,
                        onChanged: busy || !room.canChangeGuestAccess
                            ? null
                            : (value) => run(() => model.setGuests(value)),
                      ),
                      if (!room.isSpace)
                        OptionField<mx.HistoryVisibility>(
                          title: l10n.matrixHistoryVisibility,
                          description: room.encrypted
                              ? l10n.matrixHistoryKeys
                              : null,
                          value:
                              room.historyVisibility ??
                              mx.HistoryVisibility.shared,
                          options: history.keys,
                          label: (value) => history[value]!,
                          onChanged: busy || !room.canChangeHistoryVisibility
                              ? null
                              : (value) async {
                                  if (value ==
                                          mx.HistoryVisibility.worldReadable &&
                                      !await showConfirmationDialog(
                                        context,
                                        title: l10n.matrixHistoryConfirm,
                                      )) {
                                    return;
                                  }
                                  if (mounted) {
                                    await run(() => model.setHistory(value));
                                  }
                                },
                        ),
                    ],
                  ),
                  if (room.getState(mx.EventTypes.RoomPowerLevels) != null)
                    ExpressiveGroup(
                      children: [RoomPermissions(room, run, busy: busy)],
                    ),
                ],
              ),
      ),
    );
  }
}
