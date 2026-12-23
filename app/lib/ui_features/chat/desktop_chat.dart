// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

/// Chat shortcuts apply only while focus is in the conversation.
class DesktopChatFrame extends StatelessWidget {
  const DesktopChatFrame({
    super.key,
    required this.child,
    required this.onSearch,
    required this.onFocusInput,
  });

  final Widget child;
  final VoidCallback onSearch;
  final VoidCallback onFocusInput;

  @override
  Widget build(BuildContext context) {
    final meta = Theme.of(context).platform == TargetPlatform.macOS;
    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.keyF, control: !meta, meta: meta):
            onSearch,
        SingleActivator(LogicalKeyboardKey.keyL, control: !meta, meta: meta):
            onFocusInput,
      },
      child: Focus(autofocus: true, skipTraversal: true, child: child),
    );
  }
}
