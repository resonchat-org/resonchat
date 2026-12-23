// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/section_layout.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';

export 'package:resonchat/ui_core/layout/section_layout.dart' show PageSection;

/// Share the actual controls across the mobile list and the desktop categories.
class ProfileScaffold extends StatelessWidget {
  const ProfileScaffold({
    super.key,
    required this.title,
    required this.sections,
    this.busy = false,
  });
  final String title;
  final List<PageSection> sections;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final desktop = DesktopWindows.isTaskRoot(context);
    final body = desktop
        ? SectionLayout(sections: sections)
        : ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [for (final section in sections) ...section.children],
          );
    return Scaffold(
      appBar: desktop ? null : AppBar(title: Text(title)),
      body: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          Expanded(child: body),
        ],
      ),
    );
  }
}
