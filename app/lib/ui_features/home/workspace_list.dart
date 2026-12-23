// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_filter_overlay.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/home/shell_actions.dart';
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
    this.showBack = false,
    required this.child,
  });

  final String title;
  final bool showBack;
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
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final desktop = AppLayout.of(context) == AppLayout.desktop;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: showBack && !desktop,
        toolbarHeight: desktop ? 48 : null,
        title: Text(title),
        actions: [...actions, ...compactShellActions(context)],
      ),
      body: ExpressiveBackdrop(
        child: AccountFilterOverlay(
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

class EmptyWorkspaceList extends StatelessWidget {
  const EmptyWorkspaceList(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Center(
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(color: context.appColors.textSecondary),
      ),
    ),
  );
}
