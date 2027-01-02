// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/mobile_tab_route.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/widgets/list_search_field.dart';
import 'package:resonchat/ui_features/accounts/account_filter_overlay.dart';

/// The chat, contact and blog lists share the same toolbar and account filter.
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
    this.selectionCount = 0,
    this.onClearSelection,
    this.selectionActions = const [],
    this.child,
    this.slivers,
  }) : assert((child == null) != (slivers == null));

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

  /// Opens full search from the desktop field or the mobile filter button.
  final VoidCallback? onOpenSearch;

  /// Nagram-style action mode: a non-zero count replaces the normal toolbar.
  final int selectionCount;
  final VoidCallback? onClearSelection;
  final List<Widget> selectionActions;

  /// Use [child] for a fixed search row, or [slivers] to scroll it with the list.
  final Widget? child;
  final List<Widget>? slivers;

  @override
  Widget build(BuildContext context) {
    final desktop = AppLayout.isDesktop;
    final selecting = selectionCount > 0;
    // A covered mobile search field must not regain focus and reopen the IME
    // when Flutter restores the previous route. Keep the query intact.
    final suspendSearch = !desktop && ModalRoute.isCurrentOf(context) == false;

    Widget body(Widget? search) {
      final slivers = this.slivers;
      if (slivers != null) {
        return MobileTabBody(
          child: CustomScrollView(
            slivers: [
              if (search != null) SliverToBoxAdapter(child: search),
              ...slivers,
            ],
          ),
        );
      }
      final content = MobileTabBody(child: child!);
      if (search == null) return content;
      return Column(
        children: [
          search,
          Expanded(child: content),
        ],
      );
    }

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
        actions: selecting ? selectionActions : actions,
      ),
      body: Material(
        color: Colors.transparent,
        child: selecting
            ? body(null)
            : AccountFilterOverlay(
                accounts: accounts,
                selectedAccountId: accountId,
                onSelected: onAccountChanged,
                builder: (menuButton) => body(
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
                          child: ExcludeFocus(
                            excluding: suspendSearch,
                            child: ListSearchField(
                              controller: query,
                              hint: hint,
                              onChanged: onChanged,
                              onSubmitted: onSubmitted,
                              onClear: onClear,
                              onOpenSearch: desktop ? onOpenSearch : null,
                              onOpenFilters: desktop ? null : onOpenSearch,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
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
