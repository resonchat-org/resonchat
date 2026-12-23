// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/layout/section_layout.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/expressive.dart';

class SettingsLayout extends StatelessWidget {
  const SettingsLayout({super.key, required this.sections});
  final List<PageSection> sections;

  @override
  Widget build(BuildContext context) {
    final body = SectionLayout(
      sections: sections,
      stacked: AppLayout.of(context).split
          ? null
          : SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, section) in sections.indexed) ...[
                    ExpressiveSectionLabel(section.title),
                    for (final child in section.children)
                      ExpressiveEntrance(index: index, child: child),
                  ],
                ],
              ),
            ),
    );
    if (DesktopWindows.containsTask(context)) return Scaffold(body: body);
    return ExpressiveScaffold(
      title: context.l10n.settings,
      leading: const BackButton(),
      body: body,
    );
  }
}
