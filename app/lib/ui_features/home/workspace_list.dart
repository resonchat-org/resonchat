// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/state/pending.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/context_menu.dart';
import 'package:resonchat/ui_features/accounts/account_filter_overlay.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/list_search_field.dart';

/// The chat and contact lists share the same toolbar and account filter.
class WorkspaceList extends StatelessWidget {
  const WorkspaceList({
    super.key,
    required this.title,
    required this.actions,
    required this.accounts,
    required this.accountId,
    required this.onAccountChanged,
    required this.query,
    required this.hint,
    required this.onChanged,
    required this.onClear,
    this.onSubmitted,
    this.onOpenSearch,
    this.menuActions = const [],
    this.selectionCount = 0,
    this.onClearSelection,
    this.selectionActions = const [],
    required this.child,
  });

  final String title;
  final List<Widget> actions;
  final List<StoredAccount> accounts;
  final String? accountId;
  final ValueChanged<String?> onAccountChanged;
  final TextEditingController query;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onOpenSearch;

  /// Secondary actions folded into the compact overflow menu on phones.
  final List<WorkspaceMenuAction> menuActions;

  /// Nagram-style action mode: a non-zero count replaces the normal toolbar.
  final int selectionCount;
  final VoidCallback? onClearSelection;
  final List<Widget> selectionActions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final desktop = AppLayout.of(context) == AppLayout.desktop;
    final selecting = selectionCount > 0;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: selecting
            ? IconButton(
                icon: const Icon(Icons.close),
                tooltip: context.l10n.cancel,
                onPressed: onClearSelection,
              )
            : null,
        toolbarHeight: desktop ? 48 : null,
        backgroundColor: Colors.transparent,
        title: Text(
          selecting ? context.l10n.selectedCount(selectionCount) : title,
        ),
        actions: selecting
            ? [...selectionActions]
            : [
                ...actions,
                if (!desktop) _WorkspaceOverflowButton(actions: menuActions),
              ],
      ),
      body: Material(
        color: Colors.transparent,
        child: selecting
            ? child
            : AccountFilterOverlay(
                accounts: accounts,
                selectedAccountId: accountId,
                onSelected: onAccountChanged,
                builder: (menuButton) => Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.chatsHorizontalPadding,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          menuButton,
                          const SizedBox(width: 8),
                          Expanded(
                            child: ListSearchField(
                              controller: query,
                              hint: hint,
                              onChanged: onChanged,
                              onSubmitted: onSubmitted,
                              onClear: onClear,
                              onOpenSearch: onOpenSearch,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: child),
                  ],
                ),
              ),
      ),
    );
  }
}

/// A page action that lives in the compact top-bar overflow menu.
class WorkspaceMenuAction {
  const WorkspaceMenuAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
}

class _WorkspaceOverflowButton extends ConsumerWidget {
  const _WorkspaceOverflowButton({required this.actions});

  final List<WorkspaceMenuAction> actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final pending = ref.watch(actionablePendingCountProvider);
    final entries = <({IconData icon, String label, VoidCallback run})>[
      for (final action in actions)
        (icon: action.icon, label: action.label, run: action.onPressed),
      (
        icon: Icons.person_add_alt,
        label: pending > 0
            ? '${l10n.pendingRequests} ($pending)'
            : l10n.pendingRequests,
        run: () => AppNavigator.of(context).openPendingRequests(),
      ),
      (
        icon: Icons.settings_outlined,
        label: l10n.settings,
        run: () => AppNavigator.of(context).openSettings(),
      ),
    ];
    return Builder(
      builder: (anchorContext) => IconButton(
        tooltip: l10n.moreOptions,
        icon: const Icon(Icons.more_vert),
        onPressed: () async {
          final trigger = anchorContext.findRenderObject() as RenderBox?;
          final overlay =
              Overlay.of(context).context.findRenderObject() as RenderBox?;
          if (trigger == null || overlay == null) return;
          final anchor = Rect.fromPoints(
            trigger.localToGlobal(Offset.zero, ancestor: overlay),
            trigger.localToGlobal(
              trigger.size.bottomRight(Offset.zero),
              ancestor: overlay,
            ),
          );
          final picked = await showAppContextMenu<VoidCallback>(
            context,
            anchor: anchor,
            semanticLabel: l10n.moreOptions,
            entries: [
              for (final entry in entries)
                AppMenuEntry<VoidCallback>(
                  value: entry.run,
                  label: entry.label,
                  icon: entry.icon,
                ),
            ],
          );
          picked?.call();
        },
      ),
    );
  }
}

class EmptyWorkspaceList extends StatelessWidget {
  const EmptyWorkspaceList(
    this.label, {
    super.key,
    this.icon = Icons.forum_outlined,
  });

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32),
    child: ExpressiveEmptyState(icon: icon, title: label),
  );
}
