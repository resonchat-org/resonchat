// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared layout for login and registration.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_features/resonchat_logo.dart';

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
    final form = SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: child,
      ),
    );
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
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
  const AuthHeader({super.key, this.welcome, required this.subtitle});

  final String? welcome;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        if (welcome case final title?) ...[
          const ResonChatLogo(size: 64),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 6),
        ],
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
