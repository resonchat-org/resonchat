// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared layout for login and registration.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/widgets/resonchat_logo.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';

/// Circular brand mark used on welcome and account forms.
class AuthBrandMark extends StatelessWidget {
  const AuthBrandMark({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 104,
      height: 104,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryContainer,
        shape: BoxShape.circle,
      ),
      child: const ResonChatLogo(size: 68),
    );
  }
}

class AuthPageScaffold extends StatelessWidget {
  const AuthPageScaffold({
    super.key,
    required this.child,
    this.title,
    this.topAligned = false,
  });

  final Widget child;
  final String? title;
  final bool topAligned;

  @override
  Widget build(BuildContext context) {
    final inWindow = DesktopWindows.containsTask(context);
    final form = SingleChildScrollView(
      padding: inWindow
          ? const EdgeInsets.symmetric(horizontal: 20, vertical: 12)
          : const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: child,
      ),
    );
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    final scheme = Theme.of(context).colorScheme;
    final background = inWindow ? scheme.surfaceBright : scheme.surface;
    return Scaffold(
      backgroundColor: background,
      appBar: title == null && !canPop
          ? null
          : AppBar(
              leading: canPop ? const BackButton() : null,
              automaticallyImplyLeading: false,
              title: title == null ? null : Text(title!),
            ),
      body: SafeArea(
        child: topAligned
            ? Align(alignment: Alignment.topCenter, child: form)
            : Center(child: form),
      ),
    );
  }
}

class AuthHeader extends StatelessWidget {
  const AuthHeader({super.key, required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        const AuthBrandMark(),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}
