// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:resonchat/ui_core/feedback/app_notice.dart';

/// The call controls and navigation rail are siblings of the navigator.
/// Their tooltips need an overlay even when no route is visible.
class ShellOverlay extends StatefulWidget {
  const ShellOverlay({super.key, required this.child});

  final Widget child;

  @override
  State<ShellOverlay> createState() => _ShellOverlayState();
}

class _ShellOverlayState extends State<ShellOverlay> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (context) => AppNoticeScope(child: widget.child),
  );

  @override
  void didUpdateWidget(covariant ShellOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_entry.mounted) _entry.markNeedsBuild();
  }

  @override
  Widget build(BuildContext context) {
    return Overlay(initialEntries: [_entry]);
  }
}
