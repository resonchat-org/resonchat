// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

/// Compact search field shared by list panes and room directories.
class ListSearchField extends StatefulWidget {
  const ListSearchField({
    super.key,
    this.controller,
    this.hint,
    this.onChanged,
    this.onSubmitted,
    this.onOpenSearch,
    this.onOpenFilters,
    this.onClear,
    this.enabled = true,
    this.autofocus = false,
  });

  final TextEditingController? controller;
  final String? hint;
  final ValueChanged<String>? onChanged, onSubmitted;
  final VoidCallback? onOpenSearch, onOpenFilters, onClear;
  final bool enabled;
  final bool autofocus;

  @override
  State<ListSearchField> createState() => _ListSearchFieldState();
}

class _ListSearchFieldState extends State<ListSearchField> {
  TextEditingController? _local;

  @override
  void dispose() {
    _local?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = widget.controller ?? (_local ??= TextEditingController());
    final onOpenSearch = widget.onOpenSearch;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = colors.onSurfaceVariant;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppDimens.searchRadius),
      borderSide: BorderSide.none,
    );
    void clear() {
      query.clear();
      widget.onChanged?.call('');
      widget.onSubmitted?.call('');
    }

    return ValueListenableBuilder(
      valueListenable: query,
      builder: (context, value, _) => TextField(
        controller: query,
        enabled: widget.enabled,
        autofocus: widget.autofocus,
        readOnly: onOpenSearch != null,
        enableInteractiveSelection: onOpenSearch == null,
        onTap: onOpenSearch,
        mouseCursor: onOpenSearch == null ? null : SystemMouseCursors.click,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        textInputAction: TextInputAction.search,
        style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurface),
        decoration: InputDecoration(
          isDense: true,
          hintText: widget.hint,
          hintStyle: TextStyle(color: muted),
          prefixIcon: Icon(Icons.search, size: 20, color: muted),
          suffixIcon: value.text.isEmpty && widget.onOpenFilters == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (value.text.isNotEmpty)
                      IconButton(
                        icon: Icon(Icons.clear, color: muted, size: 20),
                        tooltip: context.l10n.clear,
                        onPressed: widget.onClear ?? clear,
                      ),
                    if (widget.onOpenFilters != null)
                      IconButton(
                        icon: Icon(Icons.tune, color: muted, size: 20),
                        tooltip: context.l10n.searchFilters,
                        onPressed: widget.onOpenFilters,
                      ),
                  ],
                ),
          filled: true,
          fillColor: colors.surfaceContainerHighest.withValues(alpha: 0.5),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 10,
          ),
          border: border,
          enabledBorder: border,
          focusedBorder: onOpenSearch != null
              ? border
              : border.copyWith(
                  borderSide: BorderSide(color: colors.primary, width: 1.6),
                ),
        ),
      ),
    );
  }
}
