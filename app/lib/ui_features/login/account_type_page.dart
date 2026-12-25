// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Account-type chooser shown from onboarding, following monocles chat's
// account chooser: pick the network before opening the registration form.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/login/auth_layout.dart';
import 'package:resonchat/ui_features/login/login_page.dart';
import 'package:resonchat/ui_features/login/register_page.dart';

class AccountTypePage extends StatelessWidget {
  const AccountTypePage({super.key});

  Future<void> _register(BuildContext context, ProtocolId protocol) async {
    final result = await Navigator.of(context).push<RegisteredAccount>(
      AppPageRoute<RegisteredAccount>(
        builder: (_) => RegisterPage(protocol: protocol, addAccountMode: false),
      ),
    );
    if (!context.mounted || result == null) return;
    Navigator.of(context).pushReplacement<void, void>(
      AppPageRoute<void>(
        builder: (_) => LoginPage(
          initialProtocol: protocol,
          initialUserId: result.userId,
          initialPassword: result.password,
          initialHost: result.host,
          autoConnect: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AuthPageScaffold(
      title: l10n.createAccount,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.chooseNetworkTitle,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            l10n.chooseNetworkBody,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          _NetworkChoiceCard(
            icon: Icons.forum_outlined,
            title: l10n.protocolXmpp,
            address: l10n.onboardingXmppAddress,
            body: l10n.onboardingXmppBody,
            buttonLabel: l10n.registerWithXmpp,
            featured: true,
            onTap: () => _register(context, ProtocolId.xmpp),
          ),
          const SizedBox(height: 12),
          _NetworkChoiceCard(
            icon: Icons.grid_view_outlined,
            title: l10n.protocolMatrix,
            address: l10n.onboardingMatrixAddress,
            body: l10n.onboardingMatrixBody,
            buttonLabel: l10n.registerWithMatrix,
            featured: false,
            onTap: () => _register(context, ProtocolId.matrix),
          ),
        ],
      ),
    );
  }
}

class _NetworkChoiceCard extends StatelessWidget {
  const _NetworkChoiceCard({
    required this.icon,
    required this.title,
    required this.address,
    required this.body,
    required this.buttonLabel,
    required this.featured,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String address;
  final String body;
  final String buttonLabel;
  final bool featured;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background = featured
        ? scheme.primaryContainer
        : scheme.surfaceContainerLow;
    final foreground = featured ? scheme.onPrimaryContainer : scheme.onSurface;
    final muted = featured
        ? scheme.onPrimaryContainer.withValues(alpha: 0.82)
        : scheme.onSurfaceVariant;
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(AppDimens.cardRadius),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: featured
                        ? scheme.primary
                        : scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(
                      AppDimens.controlRadius,
                    ),
                  ),
                  child: Icon(
                    icon,
                    size: 24,
                    color: featured
                        ? scheme.onPrimary
                        : scheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        address,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              body,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: muted,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            if (featured)
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: onTap,
                child: Text(buttonLabel),
              )
            else
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: onTap,
                child: Text(buttonLabel),
              ),
          ],
        ),
      ),
    );
  }
}
