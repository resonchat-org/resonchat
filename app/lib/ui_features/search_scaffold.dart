// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';

class SearchScaffold extends StatelessWidget {
  const SearchScaffold({
    super.key,
    required this.query,
    required this.hint,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.filters,
    required this.child,
    this.actions = const [],
    this.autofocus = true,
  });

  final TextEditingController query;
  final String hint;
  final ValueChanged<String> onChanged, onSubmitted;
  final VoidCallback onClear;
  final List<Widget> filters, actions;
  final bool autofocus;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !DesktopWindows.isTaskRoot(context),
        titleSpacing: 12,
        title: ValueListenableBuilder(
          valueListenable: query,
          builder: (context, value, _) => TextField(
            controller: query,
            autofocus: autofocus,
            textInputAction: TextInputAction.search,
            onSubmitted: onSubmitted,
            onChanged: onChanged,
            style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurface),
            decoration: InputDecoration(
              isDense: true,
              hintText: hint,
              prefixIcon: Icon(
                Icons.search,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              fillColor: scheme.surfaceContainerHigh,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              suffixIcon: value.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.cancel_outlined, size: 20),
                      tooltip: context.l10n.clear,
                      onPressed: onClear,
                    ),
            ),
          ),
        ),
        actions: actions,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(spacing: 8, children: filters),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

Widget searchFilterChip(
  String label, {
  Widget? avatar,
  VoidCallback? onPressed,
  VoidCallback? onDeleted,
}) => InputChip(
  avatar: avatar,
  label: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 180),
    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
  ),
  tooltip: label,
  onPressed: onPressed,
  onDeleted: onDeleted,
);

Widget? searchAccountFilter(
  WidgetRef ref,
  String? accountId,
  ValueChanged<String?> onChanged,
) {
  final context = ref.context;
  final accounts = ref.watch(accountHubProvider).accounts;
  if (accountId != null) {
    return searchFilterChip(
      accounts.where((a) => a.id == accountId).firstOrNull?.label ??
          context.l10n.account,
      avatar: AccountDot(accountId),
      onDeleted: () => onChanged(null),
    );
  }
  final enabled = accounts.where((a) => a.enabled);
  if (enabled.length < 2) return null;
  final byId = {for (final a in enabled) a.id: a};
  return OptionButton<String>(
    title: context.l10n.account,
    options: byId.keys,
    label: (id) => accountLabel(byId[id]!),
    labelBuilder: (id) => AccountInlineLabel.forAccount(byId[id]!),
    onSelected: onChanged,
    child: Chip(label: Text(context.l10n.account)),
  );
}

Widget searchTypeFilter<T extends Enum>({
  required T value,
  required Map<T, String> labels,
  required ValueChanged<T> onChanged,
  String? hint,
}) => OptionButton<T>(
  title: hint ?? labels[value]!,
  current: value,
  options: labels.keys,
  label: (option) => labels[option]!,
  onSelected: onChanged,
  child: Chip(label: Text(hint ?? labels[value]!)),
);
