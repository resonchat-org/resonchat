// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/expressive.dart';

class SettingsSection {
  const SettingsSection(
    this.title,
    this.icon,
    this.child, {
    this.keepAlive = false,
  });
  final String title;
  final IconData icon;
  final Widget child;
  final bool keepAlive;
}

class SettingsLayout extends StatefulWidget {
  const SettingsLayout({super.key, required this.sections});
  final List<SettingsSection> sections;

  @override
  State<SettingsLayout> createState() => _SettingsLayoutState();
}

class _SettingsLayoutState extends State<SettingsLayout> {
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    final sections = widget.sections;
    final wide = AppLayout.of(context).split;
    final colors = Theme.of(context).colorScheme;
    final content = SingleChildScrollView(
      key: PageStorageKey(wide ? _selected : -1),
      padding: const EdgeInsets.only(bottom: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, section) in sections.indexed) ...[
            if (!wide) ExpressiveSectionLabel(section.title),
            if (!wide || _selected == index || section.keepAlive)
              Offstage(
                offstage: wide && _selected != index,
                child: ExpressiveEntrance(
                  index: wide ? 0 : index,
                  child: section.child,
                ),
              ),
          ],
        ],
      ),
    );
    final body = !wide
        ? content
        : LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 680;
              return Row(
                children: [
                  SizedBox(
                    width: (constraints.maxWidth * 0.29).clamp(136.0, 236.0),
                    child: ListView(
                      primary: false,
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
                      children: [
                        for (final (index, section) in sections.indexed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: ListTile(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: compact ? 10 : 16,
                              ),
                              selected: index == _selected,
                              selectedColor: colors.onSecondaryContainer,
                              selectedTileColor: colors.secondaryContainer,
                              leading: compact ? null : Icon(section.icon),
                              title: Text(section.title),
                              onTap: () => setState(() => _selected = index),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: content),
                ],
              );
            },
          );
    if (DesktopWindows.containsTask(context)) {
      return Scaffold(body: body);
    }
    return ExpressiveScaffold(
      title: context.l10n.settings,
      leading: const BackButton(),
      body: body,
    );
  }
}
