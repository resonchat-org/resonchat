// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';

Future<bool> runRoomAction(
  BuildContext context,
  Future<bool> action, {
  required String failure,
  String? success,
}) async {
  Object? error;
  var ok = false;
  try {
    ok = await action;
  } catch (e) {
    error = e;
  }
  if (!context.mounted) return false;
  if (!ok) {
    AppNotice.of(context)
        .error(describeRoomError(context.l10n, error, failure));
  } else if (success != null) {
    AppNotice.of(context).success(success);
  }
  return ok;
}
