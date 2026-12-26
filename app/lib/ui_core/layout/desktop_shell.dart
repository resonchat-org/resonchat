// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/anchored_panel.dart';
import 'package:resonchat/ui_features/accounts/account_tile.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/home/count_badge.dart';
import 'package:resonchat/ui_features/home/shell_actions.dart';

final spaceSessionsProvider = Provider<List<MatrixSession>>(
  (ref) =>
      ref.watch(activeSessionsProvider).whereType<MatrixSession>().toList(),
);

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
    final blogs = ref.watch(hasXmppProvider);
    final spaces = ref.watch(spaceSessionsProvider).isNotEmpty;
    final selected = ref.watch(desktopTabProvider);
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
    }) => RailTooltip(
      message: label,
      child: IconButton(
        isSelected: selected == index,
        style: IconButton.styleFrom(
          backgroundColor: selected == index ? colors.surface : null,
          foregroundColor: selected == index
              ? colors.primary
              : colors.onSurfaceVariant,
          shape: const StadiumBorder(),
        ),
        icon: CountBadge(count: count, child: Icon(icon, size: 21)),
        onPressed: () => select(index),
      ),
    );
    final unread = ref.watch(totalUnreadProvider);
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
                    const SizedBox(height: 12),
                    destination(
                      0,
                      Icons.chat_bubble_outline,
                      l.tabChats,
                      count: unread,
                    ),
                    const SizedBox(height: 8),
                    destination(1, Icons.people_outline, l.contacts),
                    if (blogs) ...[
                      const SizedBox(height: 8),
                      destination(2, Icons.rss_feed_outlined, l.blogs),
                    ],
                    if (spaces) ...[
                      const SizedBox(height: 8),
                      destination(3, Icons.hub_outlined, l.matrixSpaces),
                    ],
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
                padding: const EdgeInsets.fromLTRB(0, 8, 8, 8),
                child: Material(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(AppDimens.cardRadius),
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
    Widget avatar(Account a, {double radius = 16}) => ContactAvatar(
      accountId: a.id,
      jid: a.userId,
      title: a.label,
      radius: radius,
    );
    // Keep space for the tip inside each button so ink reaches the menu outline.
    const itemStyle = ButtonStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.fromLTRB(23, 6, 16, 6)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder()),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return MenuAnchor(
      clipBehavior: Clip.antiAlias,
      consumeOutsideTap: true,
      style: MenuStyle(
        alignment: Alignment.topRight,
        minimumSize: const WidgetStatePropertyAll(Size(288, 0)),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        shape: const WidgetStatePropertyAll(RailBubbleBorder(tipOffset: 22)),
        side: WidgetStatePropertyAll(
          BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        backgroundColor: WidgetStatePropertyAll(
          Theme.of(context).colorScheme.surfaceContainerHigh,
        ),
        elevation: const WidgetStatePropertyAll(5),
      ),
      alignmentOffset: const Offset(5, 0),
      menuChildren: [
        for (final account in accounts)
          MenuItemButton(
            requestFocusOnHover: false,
            style: itemStyle,
            leadingIcon: avatar(account, radius: 19),
            onPressed: () {
              final nav = actions();
              if (nav != null) openAccountProfile(nav, hub, account);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 250),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    account.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (!account.enabled || account.label != account.userId)
                    Text(
                      account.enabled
                          ? account.userId
                          : '${l.accountDisabled} · ${account.userId}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ),
        MenuItemButton(
          requestFocusOnHover: false,
          style: itemStyle,
          leadingIcon: const SizedBox(
            width: 38,
            child: Icon(Icons.person_add_alt_1),
          ),
          onPressed: () => actions()?.addAccount(),
          child: Text(l.addAccount),
        ),
      ],
      builder: (context, controller, _) => RailTooltip(
        message: l.accounts,
        child: IconButton(
          onPressed: controller.isOpen
              ? controller.close
              : () => controller.open(),
          icon: first == null
              ? const Icon(Icons.account_circle_outlined)
              : avatar(first),
        ),
      ),
    );
  }
}
