// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/chat/actions/forward_target_sheet.dart';
import 'package:resonchat/ui_features/chat/matrix/chat_actions.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';

Future<void> reportMatrixEvent(
  BuildContext context,
  MatrixChatActions actions,
  ChatMessage message,
) async {
  final l10n = context.l10n;
  final reason = await showTextInputDialog(
    context,
    l10n.reportMessage,
    hint: l10n.banReasonOptional,
    description: l10n.matrixReportHint,
    submit: l10n.reportMessage,
  );
  if (reason == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await actions.report(message, reason);
    messenger.showSnackBar(SnackBar(content: Text(l10n.reportSent)));
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(describeRoomError(l10n, error, l10n.matrixActionFailed)),
      ),
    );
  }
}

Future<bool> forwardMatrixMessages(
  BuildContext context,
  MatrixChatActions actions,
  List<ChatMessage> messages, {
  String? transcript,
}) async {
  final l10n = context.l10n;
  final target = await showAdaptiveForm<String>(
    context: context,
    size: FormSize.large,
    builder: (_) => ForwardTargetSheet(
      selectionCount: messages.length,
      subtitle: l10n.matrixForwardHint,
      matrixAccountId: actions.accountId,
    ),
  );
  if (!context.mounted) return false;
  final destination = actions.destination(target, messages);
  if (destination == null) return false;
  final (:id, :name, :blocked, :warn) = destination;
  final messenger = ScaffoldMessenger.of(context);
  if (blocked) {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.unblockBeforeForward(name))),
    );
    return false;
  }
  if (warn) {
    final confirmed = await showAdaptiveForm<bool>(
      size: FormSize.confirmation,
      context: context,
      builder: (ctx) => AdaptiveDialog(
        title: Text(name),
        content: Text(l10n.matrixForwardPlain),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.forward),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;
  }
  final sent = await actions.forward(
    id,
    messages,
    l10n,
    transcript: transcript,
  );
  final total = transcript == null ? messages.length : 1;
  if (context.mounted) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          sent == total
              ? l10n.forwardedTo(name)
              : l10n.matrixForwardFailed(sent, total),
        ),
      ),
    );
  }
  return sent == total;
}
