// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

class PageSection {
  PageSection(this.title, this.icon, Widget child, {this.keepAlive = false})
    : children = [child],
      pane = null;

  const PageSection.list(
    this.title,
    this.icon,
    this.children, {
    this.keepAlive = false,
  }) : pane = null;

  /// A self-scrolling pane, such as a searchable member list.
  const PageSection.pane(this.title, this.icon, Widget child)
    : pane = child,
      children = const [],
      keepAlive = false;

  final String title;
  final IconData icon;
  final List<Widget> children;
  final Widget? pane;
  final bool keepAlive;
}

/// Category navigation for settings and desktop profiles. A stacked alternative
/// can replace both columns without losing the active category on resize.
class SectionLayout extends StatefulWidget {
  const SectionLayout({super.key, required this.sections, this.stacked});
  final List<PageSection> sections;
  final Widget? stacked;

  @override
  State<SectionLayout> createState() => _SectionLayoutState();
}

class _SectionLayoutState extends State<SectionLayout> {
  int _selected = 0;

  Widget _pane(int index, PageSection section, bool active) {
    return Offstage(
      key: ValueKey(index),
      offstage: !active,
      child: ExcludeFocus(
        excluding: !active,
        child: TickerMode(
          enabled: active,
          child:
              section.pane ??
              SingleChildScrollView(
                key: PageStorageKey(index),
                primary: false,
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: section.children,
                ),
              ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.stacked case final stacked?) return stacked;
    final sections = widget.sections;
    final selected = _selected < sections.length ? _selected : 0;
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 560;
        final sidebarWidth = (constraints.maxWidth * .27).clamp(136.0, 232.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Material(
                color: colors.surfaceBright,
                borderRadius: const BorderRadius.all(Radius.circular(24)),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  width: sidebarWidth,
                  child: ListView(
                    primary: false,
                    padding: const EdgeInsets.fromLTRB(10, 10, 10, 16),
                    children: [
                      for (final (index, section) in sections.indexed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                            ),
                            minTileHeight: 48,
                            selected: index == selected,
                            selectedColor: colors.onSecondaryContainer,
                            selectedTileColor: colors.secondaryContainer,
                            textColor: colors.onSurface,
                            iconColor: colors.onSurfaceVariant,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            leading: compact
                                ? null
                                : Icon(section.icon, size: 20),
                            title: Text(
                              section.title,
                              style: TextStyle(
                                fontWeight: index == selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                            onTap: () => setState(() => _selected = index),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Material(
                color: colors.surface,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final (index, section) in sections.indexed)
                      if (index == selected || section.keepAlive)
                        _pane(index, section, index == selected),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
