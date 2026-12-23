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
    return ListTileTheme.merge(
      visualDensity: const VisualDensity(vertical: -3),
      minVerticalPadding: 4,
      horizontalTitleGap: 10,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 560;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color: colors.surfaceContainerLow,
                child: SizedBox(
                  width: (constraints.maxWidth * .27).clamp(128.0, 220.0),
                  child: ListView(
                    primary: false,
                    padding: const EdgeInsets.fromLTRB(6, 6, 6, 12),
                    children: [
                      for (final (index, section) in sections.indexed)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                          ),
                          minLeadingWidth: 20,
                          minTileHeight: 40,
                          selected: index == selected,
                          selectedColor: colors.onSecondaryContainer,
                          selectedTileColor: colors.secondaryContainer,
                          leading: compact
                              ? null
                              : Icon(section.icon, size: 20),
                          title: Text(section.title),
                          onTap: () => setState(() => _selected = index),
                        ),
                    ],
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
      ),
    );
  }
}
