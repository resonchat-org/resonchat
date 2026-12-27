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

/// Category navigation for desktop profiles.
class SectionLayout extends StatefulWidget {
  const SectionLayout({super.key, required this.sections});
  final List<PageSection> sections;

  @override
  State<SectionLayout> createState() => _SectionLayoutState();
}

/// A scrollable section that can stay mounted while another section is open.
/// A stable PageStorageKey on this widget also restores the scroll offset.
class SectionPane extends StatelessWidget {
  const SectionPane({
    required LocalKey key,
    required this.active,
    required this.children,
    this.pane,
  }) : super(key: key);

  final bool active;
  final List<Widget> children;
  final Widget? pane;

  @override
  Widget build(BuildContext context) {
    return Offstage(
      offstage: !active,
      child: ExcludeFocus(
        excluding: !active,
        child: TickerMode(
          enabled: active,
          child:
              pane ??
              SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
        ),
      ),
    );
  }
}

class _SectionLayoutState extends State<SectionLayout> {
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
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
            Material(
              color: colors.surfaceContainerLow,
              child: SizedBox(
                width: sidebarWidth,
                child: ListView(
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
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
            Expanded(
              child: Material(
                color: colors.surface,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final (index, section) in sections.indexed)
                      if (index == selected || section.keepAlive)
                        SectionPane(
                          key: PageStorageKey(index),
                          active: index == selected,
                          pane: section.pane,
                          children: section.children,
                        ),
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
