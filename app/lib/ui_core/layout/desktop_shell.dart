// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/home/count_badge.dart';
import 'package:resonchat/ui_features/home/shell_actions.dart';

final spaceSessionsProvider = Provider<List<MatrixSession>>(
  (ref) =>
      ref.watch(activeSessionsProvider).whereType<MatrixSession>().toList(),
);

/// Desktop owns one workspace. Task windows sit above this widget, outside
/// its shortcut scope, so typing in a task cannot activate the workspace.
class DesktopShell extends ConsumerWidget {
  const DesktopShell({
    super.key,
    required this.navigatorKey,
    required this.child,
    this.blocked = false,
  });
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  final bool blocked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final account = ref
        .watch(accountHubProvider)
        .accounts
        .where((a) => a.enabled)
        .firstOrNull;
    final spaces = ref.watch(spaceSessionsProvider).isNotEmpty;
    final tab = ref.watch(homeTabIndexProvider);
    final selected = tab == 2 && !spaces ? 0 : tab;
    AppNavigator? actions() {
      final nav = navigatorKey.currentState;
      return nav == null ? null : AppNavigator(nav);
    }

    void select(int index) {
      navigatorKey.currentState?.popUntil(AppNavigator.isHomeRoute);
      ref.read(homeTabIndexProvider.notifier).state = index;
    }

    final meta = Theme.of(context).platform == TargetPlatform.macOS;
    SingleActivator shortcut(LogicalKeyboardKey key) =>
        SingleActivator(key, meta: meta, control: !meta);
    Widget destination(
      int index,
      IconData icon,
      String label, {
      int count = 0,
    }) => IconButton(
      tooltip: label,
      isSelected: selected == index,
      style: IconButton.styleFrom(
        backgroundColor: selected == index ? colors.secondaryContainer : null,
        foregroundColor: selected == index
            ? colors.onSecondaryContainer
            : colors.onSurfaceVariant,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: CountBadge(count: count, child: Icon(icon, size: 21)),
      onPressed: () => select(index),
    );
    final unread = ref.watch(totalUnreadProvider);
    final rail = Material(
      color: colors.surfaceContainerLow,
      child: SizedBox(
        width: 60,
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            primary: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    children: [
                      const SizedBox(height: 8),
                      IconButton(
                        tooltip: l.accounts,
                        onPressed: () => actions()?.openAccounts(),
                        icon: account == null
                            ? const Icon(Icons.account_circle_outlined)
                            : ContactAvatar(
                                accountId: account.id,
                                jid: account.userId,
                                title: account.label,
                                radius: 16,
                              ),
                      ),
                      const SizedBox(height: 12),
                      destination(
                        0,
                        Icons.chat_bubble_outline,
                        l.tabChats,
                        count: unread,
                      ),
                      destination(1, Icons.people_outline, l.contacts),
                      if (spaces)
                        destination(2, Icons.hub_outlined, l.matrixSpaces),
                      IconButton(
                        tooltip: l.searchMessages,
                        onPressed: () => actions()?.openSearch(),
                        icon: const Icon(Icons.search),
                      ),
                    ],
                  ),
                  Column(
                    children: [
                      PendingRequestsButton(
                        onPressed: () => actions()?.openPendingRequests(),
                      ),
                      IconButton(
                        tooltip: l.settings,
                        onPressed: () => actions()?.openSettings(),
                        icon: const Icon(Icons.settings_outlined),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return CallbackShortcuts(
      bindings: blocked
          ? const {}
          : {
              shortcut(LogicalKeyboardKey.digit1): () => select(0),
              shortcut(LogicalKeyboardKey.digit2): () => select(1),
              if (spaces) shortcut(LogicalKeyboardKey.digit3): () => select(2),
              shortcut(LogicalKeyboardKey.keyK): () => actions()?.openSearch(),
              shortcut(LogicalKeyboardKey.comma): () =>
                  actions()?.openSettings(),
            },
      child: Row(
        children: [
          IgnorePointer(
            ignoring: blocked,
            child: ExcludeFocus(excluding: blocked, child: rail),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                primary: false,
                child: SizedBox(
                  width: constraints.maxWidth.clamp(720.0, double.infinity),
                  height: constraints.maxHeight,
                  child: child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
