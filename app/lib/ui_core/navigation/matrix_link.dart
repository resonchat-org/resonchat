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
import 'package:resonchat/ui_features/accounts/account_color.dart';

Future<void> openMatrixLink(BuildContext context, MatrixLink link) async {
  final l = context.l10n;
  Object? failure;
  final container = ProviderScope.containerOf(context, listen: false);
  final sessions = container
      .read(activeSessionsProvider)
      .whereType<MatrixSession>();
  if (sessions.isNotEmpty) {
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
            Consumer(
              builder: (_, ref, _) => Column(
                children: [
                  for (final session
                      in ref
                          .watch(activeSessionsProvider)
                          .whereType<MatrixSession>())
                    ListTile(
                      title: AccountInlineLabel.forAccount(session.account),
                      onTap: () => Navigator.pop(ctx, session),
                    ),
                ],
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l.cancel),
            ),
          ],
        ),
      ),
    );
    if (selected == null || !context.mounted || AppLock.instance.locked) {
      return;
    }
    if (!identical(
      container.read(accountSessionProvider(selected.account.id)),
      selected,
    )) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l.noAccountReady)));
      return;
    }
    try {
      final result = await selected.contacts.openAddress(
        link.address,
        via: link.via.isEmpty ? null : link.via,
      );
      if (!context.mounted || AppLock.instance.locked) return;
      if (result.chatKey case final key?) {
        openChat(context, key, focusMessageAnchor: link.event);
        return;
      }
    } catch (error) {
      if (!context.mounted || AppLock.instance.locked) return;
      failure = error;
    }
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(describeRoomError(l, failure, l.operationFailed))),
  );
}
