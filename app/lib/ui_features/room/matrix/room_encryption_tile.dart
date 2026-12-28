// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/room/matrix/room_profile_viewmodel.dart';

class MatrixRoomEncryptionTile extends StatelessWidget {
  const MatrixRoomEncryptionTile(
    this.model,
    this.run, {
    super.key,
    required this.busy,
  });
  final MatrixRoomProfileViewModel model;
  final Future<void> Function(Future<void> Function()) run;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final room = model.room;
    if (room == null || room.isSpace) return const SizedBox.shrink();
    if (room.encrypted) {
      return ListTile(
        leading: const Icon(Icons.lock_outline),
        title: Text(l.matrixEncrypted),
        subtitle: Text(l.matrixEncryptionPermanent),
      );
    }
    final canEnable = model.canEnableEncryption;
    return ListTile(
      leading: const Icon(Icons.lock_open_outlined),
      title: Text(l.matrixUnencrypted),
      subtitle: canEnable ? Text(l.matrixEnableEncryption) : null,
      trailing: canEnable ? const Icon(Icons.chevron_right) : null,
      onTap: busy || !canEnable
          ? null
          : () async {
              final public = room.joinRules == mx.JoinRules.public;
              final confirmed = await showConfirmationDialog(
                context,
                title: l.matrixEnableEncryption,
                body: [
                  l.matrixEncryptionConfirm,
                  if (public) l.matrixEncryptionPublic,
                ].join('\n\n'),
                actionLabel: l.matrixEnableEncryption,
              );
              if (!context.mounted ||
                  !confirmed ||
                  !model.canEnableEncryption) {
                return;
              }
              if (!public && model.room?.joinRules == mx.JoinRules.public) {
                return;
              }
              await run(model.enableEncryption);
            },
    );
  }
}
