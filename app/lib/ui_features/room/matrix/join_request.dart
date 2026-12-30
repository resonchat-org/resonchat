// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/text_input_dialog.dart';

Future<bool> requestMatrixJoin(
  BuildContext context,
  MatrixSession session,
  String address, {
  List<String>? via,
}) async {
  final l10n = context.l10n;
  final reason = await showTextInputDialog(
    context,
    l10n.requestJoin,
    hint: l10n.banReasonOptional,
    description: address,
    submit: l10n.requestJoin,
  );
  if (reason == null || !context.mounted) return false;
  await session.rooms.requestJoin(address, reason, via: via);
  if (context.mounted) {
    AppNotice.of(context).success(l10n.joinRequested);
  }
  return true;
}
