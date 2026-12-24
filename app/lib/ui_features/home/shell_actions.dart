// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The two shell actions: pending requests and settings.
// The dock layout puts them on the chat and contact app bars. The rail layout
// puts the same actions at the bottom of the rail.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/pending.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/anchored_panel.dart';
import 'package:resonchat/ui_features/home/count_badge.dart';
import 'package:resonchat/ui_features/pending/pending_requests_page.dart';

/// App-bar actions for the dock layout. The rail owns these instead.
List<Widget> compactShellActions(BuildContext context) {
  if (AppLayout.of(context).split) {
    return const [];
  }
  final l10n = context.l10n;
  return [
    const PendingRequestsButton(),
    IconButton(
      icon: const Icon(Icons.settings),
      tooltip: l10n.settings,
      onPressed: () => AppNavigator.of(context).openSettings(),
    ),
  ];
}

/// Pending-requests entry with a red count of incoming items.
class PendingRequestsButton extends ConsumerWidget {
  const PendingRequestsButton({super.key, this.color, this.onPressed});

  final Color? color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final count = ref.watch(actionablePendingCountProvider);
    final rail = AppLayout.of(context).split;
    final button = IconButton(
      tooltip: rail ? null : l10n.pendingRequests,
      color: color,
      onPressed:
          onPressed ?? () => AppNavigator.of(context).openPendingRequests(),
      icon: CountBadge(count: count, child: const Icon(Icons.person_add_alt)),
    );
    return rail
        ? RailTooltip(message: l10n.pendingRequests, child: button)
        : button;
  }
}

/// Snackbar when the incoming-request count grows, including the first
/// time the shell sees a non-zero count.
void remindPendingRequests(BuildContext context, WidgetRef ref) {
  ref.listen<int>(actionablePendingCountProvider, (prev, next) {
    if (next <= 0) return;
    if (prev != null && next <= prev) return;
    if (pendingRequestsOpen) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final nav = Navigator.maybeOf(context);
    if (messenger == null || nav == null) return;
    final l10n = context.l10n;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.pendingRequestsReminder(next)),
          action: SnackBarAction(
            label: l10n.viewAction,
            onPressed: () => AppNavigator(nav).openPendingRequests(),
          ),
        ),
      );
  });
}
