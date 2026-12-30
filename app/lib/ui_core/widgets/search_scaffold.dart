// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';

class SearchScaffold extends StatefulWidget {
  const SearchScaffold({
    super.key,
    required this.query,
    required this.hint,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.filters,
    required this.child,
    this.activeFilters = 0,
    this.onReset,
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
  final int activeFilters;
  final VoidCallback? onReset;

  @override
  State<SearchScaffold> createState() => _SearchScaffoldState();
}

class _SearchScaffoldState extends State<SearchScaffold> {
  // The mobile entry point already requested filters. Start expanded.
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final desktop = AppLayout.isDesktop;
    final controls = [
      ...widget.filters,
      if (widget.activeFilters > 1 && widget.onReset != null)
        TextButton.icon(
          onPressed: widget.onReset,
          icon: const Icon(Icons.restart_alt),
          label: Text(context.l10n.reset),
        ),
    ];
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !DesktopWindows.isTaskRoot(context),
        titleSpacing: 12,
        title: ValueListenableBuilder(
          valueListenable: widget.query,
          builder: (context, value, _) => TextField(
            controller: widget.query,
            autofocus: widget.autofocus,
            textInputAction: TextInputAction.search,
            onSubmitted: widget.onSubmitted,
            onChanged: widget.onChanged,
            style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurface),
            decoration: InputDecoration(
              isDense: true,
              hintText: widget.hint,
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
                      onPressed: widget.onClear,
                    ),
            ),
          ),
        ),
        actions: [
          if (!desktop && controls.isNotEmpty)
            IconButton(
              tooltip: context.l10n.searchFilters,
              isSelected: _expanded,
              selectedIcon: const Icon(Icons.expand_less),
              icon: Badge.count(
                count: widget.activeFilters,
                isLabelVisible: widget.activeFilters > 0,
                child: const Icon(Icons.filter_list),
              ),
              onPressed: () => setState(() => _expanded = !_expanded),
            ),
          ...widget.actions,
        ],
      ),
      body: LayoutBuilder(
        builder: (_, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if ((desktop || _expanded) && controls.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * .45,
                ),
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                  child: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: controls,
                  ),
                ),
              ),
            Expanded(child: widget.child),
          ],
        ),
      ),
    );
  }
}
