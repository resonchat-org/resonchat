// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';

Future<void> openMatrixLink(
  BuildContext context,
  MatrixLink? link, {
  MatrixSession? account,
}) async {
  final l = context.l10n;
  Object? failure;
  final sessions = account != null
      ? [account]
      : ProviderScope.containerOf(
          context,
          listen: false,
        ).read(activeSessionsProvider).whereType<MatrixSession>().toList();
  if (link != null && sessions.isNotEmpty) {
    final selected = await showAdaptiveForm<MatrixSession>(
      context: context,
      builder: (ctx) => AdaptiveDialog(
        title: Text(l.matrixLinkAccountHint),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                [link.address, ?link.event, ...link.via].join('\n'),
                textDirection: TextDirection.ltr,
              ),
            ),
            for (final s in sessions)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, s),
                child: Text(s.account.userId),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l.cancel),
            ),
          ],
        ),
      ),
    );
    if (selected == null ||
        !context.mounted ||
        AppLock.instance.needsDisguise) {
      return;
    }
    try {
      final result = await selected.contacts.openAddress(
        link.address,
        via: link.via.isEmpty ? null : link.via,
      );
      if (!context.mounted || AppLock.instance.needsDisguise) return;
      if (result.chatKey case final key?) {
        openChat(context, key, focusMessageAnchor: link.event);
        return;
      }
    } catch (error) {
      if (!context.mounted || AppLock.instance.needsDisguise) return;
      failure = error;
    }
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(describeRoomError(l, failure, l.operationFailed))),
  );
}
