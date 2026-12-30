// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/confirmation_dialog.dart';

Future<void> changeMatrixBlock(
  BuildContext context,
  MatrixSession session,
  String id,
) async {
  final blocked = session.blocks.contains(id);
  final l10n = context.l10n;
  final title = blocked ? l10n.unblockContact(id) : l10n.blockContact(id);
  if (!await showConfirmationDialog(
    context,
    title: title,
    destructive: !blocked,
    body: blocked ? l10n.unblockContactSubtitle : l10n.matrixBlockHint,
    actionLabel: l10n.confirmAction,
  )) {
    return;
  }
  await session.blocks.set(id, !blocked);
  if (context.mounted) {
    AppNotice.of(context)
        .success(blocked ? l10n.contactUnblocked : l10n.contactBlocked);
  }
}
