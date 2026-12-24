// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/anchored_panel.dart';
import 'package:resonchat/ui_features/home/count_badge.dart';
import 'package:resonchat/ui_features/home/shell_actions.dart';

/// Expanded mobile navigation beside the current page.
class RailFrame extends StatelessWidget {
  const RailFrame({
    super.key,
    required this.navigatorKey,
    required this.child,
    required this.tab,
    required this.onSelect,
    this.blocked = false,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  final int tab;
  final ValueChanged<int> onSelect;
  final bool blocked;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Main content keeps a left-edge radius beside the rail. Same page
    // background as the rail so the corner crescents read cleanly.
    const contentRadius = BorderRadius.only(
      topLeft: Radius.circular(kSplitContentRadius),
      bottomLeft: Radius.circular(kSplitContentRadius),
    );
    return ColoredBox(
      color: scheme.surface,
      child: Row(
        children: [
          IgnorePointer(
            ignoring: blocked,
            child: ExcludeFocus(
              excluding: blocked,
              child: _WorkspaceRail(
                navigatorKey: navigatorKey,
                tab: tab,
                onSelect: onSelect,
              ),
            ),
          ),
          Expanded(
            child: ClipRRect(borderRadius: contentRadius, child: child),
          ),
        ],
      ),
    );
  }
}

class _WorkspaceRail extends ConsumerWidget {
  const _WorkspaceRail({
    required this.navigatorKey,
    required this.tab,
    required this.onSelect,
  });
  final int tab;
  final ValueChanged<int> onSelect;

  final GlobalKey<NavigatorState> navigatorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final unread = ref.watch(totalUnreadProvider);
    Widget chatsIcon(IconData icon) =>
        CountBadge(count: unread, child: Icon(icon));
    return NavigationRail(
      selectedIndex: tab,
      onDestinationSelected: onSelect,
      labelType: NavigationRailLabelType.all,
      backgroundColor: scheme.surface,
      indicatorColor: scheme.secondaryContainer,
      indicatorShape: const StadiumBorder(),
      selectedIconTheme: IconThemeData(
        color: scheme.onSecondaryContainer,
        size: 24,
      ),
      unselectedIconTheme: IconThemeData(
        color: scheme.onSurfaceVariant,
        size: 24,
      ),
      selectedLabelTextStyle: theme.textTheme.labelMedium?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: theme.textTheme.labelMedium?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
      scrollable: true,
      trailingAtBottom: true,
      trailing: Padding(
        // Same 9dp the chat composer keeps under its island.
        padding: const EdgeInsets.only(bottom: 9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PendingRequestsButton(
              color: scheme.onSurfaceVariant,
              onPressed: () {
                final nav = navigatorKey.currentState;
                if (nav != null) AppNavigator(nav).openPendingRequests();
              },
            ),
            RailTooltip(
              message: l10n.settings,
              child: IconButton(
                icon: const Icon(Icons.settings_outlined),
                color: scheme.onSurfaceVariant,
                onPressed: () {
                  final nav = navigatorKey.currentState;
                  if (nav != null) AppNavigator(nav).openSettings();
                },
              ),
            ),
          ],
        ),
      ),
      destinations: [
        NavigationRailDestination(
          icon: chatsIcon(Icons.chat_bubble_outline),
          selectedIcon: chatsIcon(Icons.chat_bubble),
          label: Text(l10n.tabChats),
        ),
        NavigationRailDestination(
          icon: const Icon(Icons.people_outline),
          selectedIcon: const Icon(Icons.people),
          label: Text(l10n.contacts),
        ),
        NavigationRailDestination(
          icon: const Icon(Icons.person_outline),
          selectedIcon: const Icon(Icons.person),
          label: Text(l10n.tabMe),
        ),
      ],
    );
  }
}
