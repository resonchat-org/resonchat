// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/overlays/anchored_panel.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_tile.dart';
import 'package:resonchat/ui_features/accounts/desktop_account_menu.dart';
import 'package:resonchat/ui_features/home/count_badge.dart';
import 'package:resonchat/ui_features/home/shell_actions.dart';

final desktopTabProvider = Provider<int>(
  (ref) => switch (ref.watch(homeTabIndexProvider)) {
    2 when !ref.watch(hasXmppProvider) => 0,
    3 when ref.watch(spaceSessionsProvider).isEmpty => 0,
    final index => index,
  },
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
    final spaces = ref.watch(spaceSessionsProvider).isNotEmpty;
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
    final rail = SizedBox(
      width: 64,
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
                    _AccountMenu(actions),
                    const SizedBox(height: 8),
                    _WorkspaceTabs(spaces: spaces, onSelect: select),
                  ],
                ),
                Column(
                  children: [
                    PendingRequestsButton(
                      color: colors.onSurfaceVariant,
                      onPressed: () => actions()?.openPendingRequests(),
                    ),
                    RailTooltip(
                      message: l.settings,
                      child: IconButton(
                        color: colors.onSurfaceVariant,
                        onPressed: () => actions()?.openSettings(),
                        icon: const Icon(Icons.settings_outlined),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Material(
      color: colors.surfaceContainerHighest,
      child: CallbackShortcuts(
        bindings: blocked
            ? const {}
            : {
                shortcut(LogicalKeyboardKey.digit1): () => select(0),
                shortcut(LogicalKeyboardKey.digit2): () => select(1),
                shortcut(LogicalKeyboardKey.digit3): () => select(2),
                if (spaces)
                  shortcut(LogicalKeyboardKey.digit4): () => select(3),
                shortcut(LogicalKeyboardKey.keyK): () =>
                    actions()?.openSearch(),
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
              child: Padding(
                // Keep the top rail cutout without a gutter around the
                // window edges that the workspace content meets.
                padding: EdgeInsets.only(top: AppDimens.workspaceInsets.top),
                child: Material(
                  color: colors.surface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(AppDimens.cardRadius),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      primary: false,
                      child: SizedBox(
                        width: constraints.maxWidth.clamp(
                          720.0,
                          double.infinity,
                        ),
                        height: constraints.maxHeight,
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkspaceTabs extends ConsumerWidget {
  const _WorkspaceTabs({required this.spaces, required this.onSelect});

  final bool spaces;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final selected = ref.watch(desktopTabProvider);
    final unread = ref.watch(totalUnreadProvider);
    final tabs = [
      (id: 0, icon: Icons.chat_bubble_outline, label: l.tabChats),
      (id: 1, icon: Icons.people_outline, label: l.contacts),
      if (ref.watch(hasXmppProvider))
        (id: 2, icon: Icons.rss_feed_outlined, label: l.blogs),
      if (spaces) (id: 3, icon: Icons.hub_outlined, label: l.matrixSpaces),
    ];
    // Spaces keeps its tab ID even when Blogs is absent.
    final slot = tabs.indexWhere((tab) => tab.id == selected);
    const shape = StadiumBorder();
    return Stack(
      alignment: Alignment.topCenter,
      children: [
        AnimatedSlide(
          offset: Offset(0, slot.toDouble()),
          duration: motionDuration(context, kMotionBase),
          curve: motionCurve(context, kMotionBaseCurve),
          child: SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: shape,
                  color: colors.surface,
                ),
              ),
            ),
          ),
        ),
        Column(
          children: [
            for (final tab in tabs)
              RailTooltip(
                message: tab.label,
                child: IconButton(
                  isSelected: selected == tab.id,
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.padded,
                    foregroundColor: selected == tab.id
                        ? colors.primary
                        : colors.onSurfaceVariant,
                    shape: shape,
                  ),
                  icon: CountBadge(
                    count: tab.id == 0 ? unread : 0,
                    child: Icon(tab.icon, size: 21),
                  ),
                  onPressed: () => onSelect(tab.id),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// The rail sits outside the workspace Navigator. Anchor the menu here and
/// open the selected task through the workspace once the menu has closed.
class _AccountMenu extends ConsumerWidget {
  const _AccountMenu(this.actions);
  final AppNavigator? Function() actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hub = ref.watch(accountHubProvider);
    final accounts = hub.accounts;
    final first =
        accounts.where((a) => a.enabled).firstOrNull ?? accounts.firstOrNull;
    final l = context.l10n;
    return DesktopAccountMenu(
      accounts: accounts,
      onAccount: (account) {
        final nav = actions();
        if (nav != null) openAccountProfile(nav, account);
      },
      onAdd: () => actions()?.addAccount(),
      builder: (context, controller, _) => RailTooltip(
        message: l.accounts,
        child: IconButton(
          onPressed: controller.isOpen
              ? controller.close
              : () => controller.open(),
          icon: first == null
              ? const Icon(Icons.account_circle_outlined)
              : accountMenuAvatar(first),
        ),
      ),
    );
  }
}
